/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../log/app_log.dart';

/// Windows 外壳调用（`shell32!ShellExecuteW`）。
///
/// 桌面端「打开文件 / 定位文件 / 打开链接」原先用 [Process.start] 直接拉
/// `explorer.exe`、`rundll32.exe`：
///
/// * 外部程序可能被系统分配到控制台，用户会看到一闪而过的黑色命令行窗口；
/// * Dart 会把含空格的参数整体加引号，`/select,C:\我的 下载\a.mp4` 变成
///   `"/select,C:\我的 下载\a.mp4"`，资源管理器只打开父目录、不选中文件；
/// * 路径带引号或非法字符时拼出来的命令行不可控。
///
/// [ShellExecuteW] 由外壳直接派发，不创建窗口、参数一次传完，也自然跟随用户的
/// 默认浏览器。任何一步失败都返回 `false`，调用方回退到原有实现。
abstract final class WindowsShell {
  WindowsShell._();

  /// `SW_SHOWNORMAL`：让外壳按常规方式显示目标窗口。
  static const int _swShowNormal = 1;

  /// ShellExecuteW 的返回值小于等于 32 时表示错误码。
  static const int _hinstanceErrorMax = 32;

  static final RegExp _illegalQuote = RegExp(r'["\u0000-\u001f]');

  /// 把字符串编码为 UTF-16LE 字节流并以一个 `NUL`（两个 0 字节）结尾。
  ///
  /// Dart 字符串本身就是 UTF-16 代码单元序列，代理对原样保留即可；手写编码器
  /// 不依赖 `package:ffi` 的宽字符扩展，也能在任意宿主平台上单测。
  @visibleForTesting
  static List<int> encodeUtf16Z(String value) {
    final bytes = List<int>.filled((value.length + 1) * 2, 0);
    for (var i = 0; i < value.length; i++) {
      final unit = value.codeUnitAt(i);
      bytes[i * 2] = unit & 0xFF;
      bytes[i * 2 + 1] = (unit >> 8) & 0xFF;
    }
    return bytes;
  }

  /// 资源管理器「在文件夹中选中该文件」的命令行参数。
  ///
  /// 必须是 `/select,"路径"`（逗号后不能有空格，只引住路径），否则 Windows 11
  /// 会忽略 `/select` 只打开目录。
  @visibleForTesting
  static String explorerSelectArguments(String path) {
    final clean = path.replaceAll(_illegalQuote, '').trim();
    if (clean.isEmpty) return '';
    return '/select,"$clean"';
  }

  /// `explorer.exe` 的绝对路径；缺 `SystemRoot` / `WINDIR` 时退回裸文件名。
  @visibleForTesting
  static String explorerPathFrom(Map<String, String> environment) {
    final root =
        (environment['SystemRoot'] ?? environment['WINDIR'] ?? '').trim();
    if (root.isEmpty) return 'explorer.exe';
    return p.Context(style: p.Style.windows).joinAll([root, 'explorer.exe']);
  }

  /// 仅在当前进程环境里存在 `LOCALAPPDATA` 且创建成功时推导 WebView2 目录。
  @visibleForTesting
  static String webViewDataFolderFrom(Map<String, String> environment) {
    final base = (environment['LOCALAPPDATA'] ?? '').trim();
    if (base.isEmpty) return '';
    return p.Context(style: p.Style.windows).joinAll([base, 'YunX', 'WebView2']);
  }

  static DynamicLibrary? _shell32;
  static DynamicLibrary? _kernel32;
  static bool _webViewFolderReady = false;

  /// 打开文件、文件夹或链接。返回是否成功派发给外壳。
  static bool open(String target) => _execute('open', target, '');

  /// 在资源管理器中打开并选中 [path]。文件不存在时只打开所在目录。
  static bool reveal(String path, {Map<String, String>? environment}) {
    final clean = path.replaceAll(_illegalQuote, '').trim();
    if (clean.isEmpty) return false;
    if (_entityExists(clean)) {
      return _execute(
        'open',
        explorerPathFrom(environment ?? Platform.environment),
        explorerSelectArguments(clean),
      );
    }
    return open(clean);
  }

  /// 路径是否存在。非法路径 / 权限问题一律当不存在处理，交给外壳自己报错。
  static bool _entityExists(String path) {
    try {
      return FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
    } catch (_) {
      return false;
    }
  }

  /// 把 WebView2 的用户数据目录固定到 `%LOCALAPPDATA%\YunX\WebView2`。
  ///
  /// 必须在创建任何 WebView2 环境之前调用；目录建不出来（比如用户目录被
  /// 重定向到只读位置）时保持默认行为，不设置环境变量。
  static void prepareWebViewDataFolder({Map<String, String>? environment}) {
    if (_webViewFolderReady) return;
    try {
      final folder = webViewDataFolderFrom(
        environment ?? Platform.environment,
      );
      if (folder.isEmpty) return;
      Directory(folder).createSync(recursive: true);
      if (setEnvironmentVariable('WEBVIEW2_USER_DATA_FOLDER', folder)) {
        _webViewFolderReady = true;
      }
    } catch (_) {
      // 失败就不干预，让 WebView2 用默认目录。
    }
  }

  /// `kernel32!SetEnvironmentVariableW`：只影响本进程。
  @visibleForTesting
  static bool setEnvironmentVariable(String name, String value) {
    _WideString? key;
    _WideString? data;
    try {
      key = _writeWide(calloc, name);
      data = _writeWide(calloc, value);
      final lib = _kernel32 ??= DynamicLibrary.open('kernel32.dll');
      final setter = lib.lookupFunction<_SetEnvNative, _SetEnvDart>(
        'SetEnvironmentVariableW',
      );
      return setter(key, data) != 0;
    } catch (error) {
      _logFailure('SetEnvironmentVariableW', error);
      return false;
    } finally {
      if (key != null) calloc.free(key);
      if (data != null) calloc.free(data);
    }
  }

  static bool _execute(String operation, String target, String parameters) {
    if (target.trim().isEmpty) return false;
    try {
      final verb = _writeWide(calloc, operation);
      final file = _writeWide(calloc, target);
      final args = parameters.isEmpty
          ? nullptr
          : _writeWide(calloc, parameters);
      try {
        final lib = _shell32 ??= DynamicLibrary.open('shell32.dll');
        final shellExecute =
            lib.lookupFunction<_ShellExecuteNative, _ShellExecuteDart>(
              'ShellExecuteW',
            );
        final result = shellExecute(
          nullptr, // hWnd
          verb, // lpOperation: "open"
          file, // lpFile: 文件 / 文件夹 / URL
          args, // lpParameters
          nullptr, // lpDirectory
          _swShowNormal,
        );
        return result > _hinstanceErrorMax;
      } finally {
        calloc.free(verb);
        calloc.free(file);
        if (args.address != 0) calloc.free(args);
      }
    } catch (error) {
      _logFailure('ShellExecuteW', error);
      return false;
    }
  }

  static Pointer<Uint16> _writeWide(Allocator allocator, String value) {
    final bytes = encodeUtf16Z(value);
    final pointer = allocator<Uint16>(bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    return pointer;
  }

  static void _logFailure(String api, Object error) {
    // 外壳调用失败不影响业务：调用方会退回 Process.start。
    AppLog.instance.warning('Windows $api 调用失败：$error');
  }
}

/// FFI 里只传 `nullptr` 的槽位（`HWND`、`lpDirectory`）。元素类型没有实际
/// 含义，避免依赖 `dart:ffi` 的 `Void`/`NativeVoid` 命名差异。
typedef _NullSlot = Pointer<Uint16>;

/// `LPCWSTR`：UTF-16 宽字符串指针。
typedef _WideString = Pointer<Uint16>;

typedef _ShellExecuteNative =
    IntPtr Function(
      _NullSlot,
      _WideString,
      _WideString,
      _WideString,
      _NullSlot,
      Int32,
    );

typedef _ShellExecuteDart =
    int Function(
      _NullSlot,
      _WideString,
      _WideString,
      _WideString,
      _NullSlot,
      int,
    );

typedef _SetEnvNative = Int32 Function(_WideString, _WideString);
typedef _SetEnvDart = int Function(_WideString, _WideString);
