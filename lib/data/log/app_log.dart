/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';

/// 应用日志与崩溃记录。
///
/// Dart 日志写在应用私有目录的 `logs/`（Android 是 `files/logs`）。Windows 的
/// 原生崩溃报告由 `windows/runner/crash_handler.cpp` 写到
/// `%LOCALAPPDATA%\YunX\crash`——安装到 Program Files 时应用目录不可写，崩溃时
/// 必须落在用户目录。两个目录都会被日志页一起读取。
class AppLog {
  AppLog._();

  static final AppLog instance = AppLog._();

  static const int _maxBytes = 1024 * 1024;
  static const String _fileName = 'yunx.log';

  Directory? _directory;

  /// Windows 原生崩溃报告目录（`%LOCALAPPDATA%\YunX\crash`）。
  ///
  /// `crash_handler.cpp` 写在这里，而不是 Dart 侧的 support 目录：安装到
  /// Program Files 时应用没有写自己目录的权限，崩溃时也必须能落盘。
  Directory? _nativeDirectory;

  Future<void> _writeQueue = Future<void>.value();
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  Directory? get directory => _directory;

  /// 等待当前异步日志队列落盘。
  Future<void> flush() => _writeQueue;

  /// 从环境变量推导原生崩溃目录；非 Windows 或缺变量时返回 null。
  @visibleForTesting
  static Directory? nativeLogDirectoryFrom(
    Map<String, String> environment, {
    required bool isWindows,
  }) {
    if (!isWindows) return null;
    final base = (environment['LOCALAPPDATA'] ?? '').trim();
    if (base.isEmpty) return null;
    // 路径风格跟随目标系统，不用宿主平台的 p.join：非 Windows 上也能测。
    final context = p.Context(style: p.Style.windows);
    return Directory(context.joinAll([base, 'YunX', 'crash']));
  }

  Future<void> init({Directory? directory}) async {
    if (_directory != null) return;
    try {
      _directory =
          directory ??
          Directory(
            p.join((await getApplicationSupportDirectory()).path, 'logs'),
          );
      await _directory!.create(recursive: true);
      final native = nativeLogDirectoryFrom(
        Platform.environment,
        isWindows: Platform.isWindows,
      );
      if (native != null && await native.exists()) _nativeDirectory = native;
      await _trimIfNeeded();
      await _write('INFO', '应用启动 v${AppInfo.version}');
    } catch (_) {
      _directory = null;
    }
  }

  /// 一般日志。写入失败不影响业务。
  void info(String message) {
    unawaited(_write('INFO', message));
  }

  void warning(String message) {
    unawaited(_write('WARN', message));
  }

  /// 崩溃日志使用同步写入，尽量保证进程退出前落盘。
  void error(String message, {Object? error, StackTrace? stack}) {
    final text = _format('ERROR', message, error: error, stack: stack);
    final dir = _directory;
    if (dir == null) {
      debugPrint(text);
      return;
    }
    try {
      final file = File(p.join(dir.path, _fileName));
      file.writeAsStringSync(text, mode: FileMode.append, flush: true);
      revision.value++;
    } catch (_) {
      debugPrint(text);
    }
  }

  Future<void> _write(String level, String message) {
    final dir = _directory;
    if (dir == null) return Future<void>.value();
    _writeQueue = _writeQueue.then((_) async {
      try {
        final file = File(p.join(dir.path, _fileName));
        await file.writeAsString(
          _format(level, message),
          mode: FileMode.append,
          flush: true,
        );
        await _trimIfNeeded();
        revision.value++;
      } catch (_) {
        // 日志失败不能影响业务
      }
    });
    return _writeQueue;
  }

  String _format(
    String level,
    String message, {
    Object? error,
    StackTrace? stack,
  }) {
    final now = DateTime.now().toIso8601String();
    final buffer = StringBuffer('[$now] [$level] $message\n');
    if (error != null) buffer.writeln(error);
    if (stack != null) buffer.writeln(stack);
    return buffer.toString();
  }

  /// 保留尾部 [keepBytes] 字节，并回退到下一个整行起点。
  ///
  /// 直接按字节切会把 UTF-8 多字节字符（中文日志、堆栈）截成半个序列，
  /// `readAsString()` 随即抛异常，日志页就什么都读不出来了。
  @visibleForTesting
  static List<int> trimTail(List<int> bytes, int keepBytes) {
    if (bytes.length <= keepBytes) return bytes;
    var start = bytes.length - keepBytes;
    final next = bytes.indexOf(0x0A, start);
    if (next != -1 && next + 1 < bytes.length) {
      start = next + 1;
    } else {
      // 窗口里没有完整行：往前扩到上一个行首，宁可多留也不要截出半个字符。
      final prev = bytes.lastIndexOf(0x0A, start);
      start = prev < 0 ? 0 : prev + 1;
    }
    return bytes.sublist(start);
  }

  Future<void> _trimIfNeeded() async {
    final dir = _directory;
    if (dir == null) return;
    final file = File(p.join(dir.path, _fileName));
    if (!await file.exists()) return;
    final length = await file.length();
    if (length <= _maxBytes) return;
    final bytes = await file.readAsBytes();
    final keep = trimTail(bytes, _maxBytes ~/ 2);
    await file.writeAsBytes(keep, flush: true);
  }

  /// 列出 Dart 日志与原生崩溃报告，按修改时间从新到旧排序。
  @visibleForTesting
  static List<File> collectLogFiles(Iterable<Directory> directories) {
    final files = <File>[];
    for (final dir in directories) {
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (ext == '.log' || ext == '.txt') files.add(entity);
      }
    }
    files.sort((a, b) {
      try {
        final at = a.statSync().modified;
        final bt = b.statSync().modified;
        final byTime = bt.compareTo(at);
        if (byTime != 0) return byTime;
      } catch (_) {}
      return b.path.compareTo(a.path);
    });
    return files;
  }

  /// Dart 日志目录 + 原生崩溃目录（存在时）。
  List<Directory> _logDirectories() {
    final native =
        _nativeDirectory ??
        nativeLogDirectoryFrom(
          Platform.environment,
          isWindows: Platform.isWindows,
        );
    return [
      _directory!,
      if (native != null && native.existsSync()) native,
    ];
  }

  /// 读取 Flutter 日志与原生崩溃日志。
  Future<String> readAll() async {
    final dir = _directory;
    if (dir == null) return '日志目录不可用';
    final files = collectLogFiles(_logDirectories());
    if (files.isEmpty) return '暂无日志';
    final buffer = StringBuffer();
    for (final file in files) {
      try {
        buffer.writeln('===== ${p.basename(file.path)} =====');
        // allowMalformed：老日志里可能有被截断的多字节字符，不能因此整页空白。
        buffer.writeln(
          utf8.decode(await file.readAsBytes(), allowMalformed: true),
        );
      } catch (_) {
        // 忽略单个文件读取失败
      }
    }
    return buffer.toString();
  }

  Future<void> clear() async {
    final dir = _directory;
    if (dir == null) return;
    for (final target in _logDirectories()) {
      try {
        for (final file in collectLogFiles([target])) {
          await file.delete();
        }
      } catch (_) {
        // 清空失败不影响业务
      }
    }
    await _write('INFO', '日志已清空');
    revision.value++;
  }
}
