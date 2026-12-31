/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class GopeedException implements Exception {
  GopeedException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GopeedRuntimeStatus {
  const GopeedRuntimeStatus({
    required this.started,
    this.port,
    this.maxRunning = 0,
    this.total = 0,
    this.running = 0,
    this.waiting = 0,
    this.paused = 0,
    this.completed = 0,
    this.failed = 0,
    this.error,
  });

  const GopeedRuntimeStatus.stopped({this.error})
    : started = false,
      port = null,
      maxRunning = 0,
      total = 0,
      running = 0,
      waiting = 0,
      paused = 0,
      completed = 0,
      failed = 0;

  final bool started;
  final int? port;
  final int maxRunning;
  final int total;
  final int running;
  final int waiting;
  final int paused;
  final int completed;
  final int failed;
  final String? error;
}

class GopeedTaskStatus {
  const GopeedTaskStatus({
    required this.status,
    required this.downloaded,
    required this.total,
    required this.speed,
  });

  final String status;
  final int downloaded;
  final int total;
  final int speed;

  bool get isDone => status == 'done';
  bool get isRunning =>
      status == 'running' || status == 'ready' || status == 'wait';
  bool get isWaiting => status == 'wait' || status == 'ready';
  bool get isPaused => status == 'pause';
  bool get isError => status == 'error';
}

/// Gopeed Go 内核：由原生 AAR/DLL 在 127.0.0.1 启动 REST 服务，
/// Flutter 只负责任务编排和 UI，不再自己实现分片内核。
class GopeedEngine {
  GopeedEngine({MethodChannel? channel, Dio? dio})
    : _channel = channel ?? const MethodChannel('yunx/gopeed'),
      _dio = dio ?? Dio();

  static const _startTimeout = Duration(seconds: 20);

  final MethodChannel _channel;
  final Dio _dio;
  int? get port => _port;
  int? _port;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    final support = await getApplicationSupportDirectory();
    final temp = await getTemporaryDirectory();
    final storage = Directory('${support.path}/gopeed');
    final tempDir = Directory('${temp.path}/gopeed');
    await storage.create(recursive: true);
    await tempDir.create(recursive: true);
    final token = _randomToken();
    final config = jsonEncode({
      'network': 'tcp',
      'address': '127.0.0.1:0',
      'storage': 'bolt',
      'storageDir': storage.path,
      'tempDir': tempDir.path,
      'refreshInterval': 500,
      'apiEnable': true,
      'mcpEnable': false,
      'apiToken': token,
    });
    final int port;
    if (Platform.isWindows) {
      port = _startWindows(config);
    } else {
      port =
          await _channel
              .invokeMethod<int>('start', {'config': config})
              .timeout(_startTimeout) ??
          0;
    }
    if (port <= 0) {
      throw GopeedException('Gopeed 内核启动失败');
    }
    _port = port;
    _dio.options = BaseOptions(
      baseUrl: 'http://127.0.0.1:$port/api/v1',
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 30),
      headers: {'X-Api-Token': token},
      responseType: ResponseType.json,
    );
    _started = true;
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _port = null;
    try {
      if (Platform.isWindows) {
        _stopWindows();
      } else {
        await _channel.invokeMethod<void>('stop');
      }
    } catch (_) {
      // 应用退出阶段不再抛出，避免阻塞 dispose
    }
  }

  static Map<String, Object?> taskPayload({
    required String url,
    required String fileName,
    required String downloadDir,
    required Map<String, String> headers,
    int chunks = 8,
    bool skipVerifyCert = false,
  }) {
    return {
      'req': {
        'url': url,
        if (headers.isNotEmpty) 'extra': {'header': headers},
        // Gopeed 的 Request.SkipVerifyCert：只影响这条下载任务，跟随隐藏调试开关。
        if (skipVerifyCert) 'skipVerifyCert': true,
      },
      'opts': {
        'name': fileName,
        'path': downloadDir,
        'skipAutoCategorize': true,
        'extra': {'connections': chunks.clamp(1, 512)},
      },
    };
  }

  Future<String> createTask({
    required String url,
    required String fileName,
    required String downloadDir,
    required Map<String, String> headers,
    int chunks = 8,
    bool skipVerifyCert = false,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/tasks',
      data: taskPayload(
        url: url,
        fileName: fileName,
        downloadDir: downloadDir,
        headers: headers,
        chunks: chunks,
        skipVerifyCert: skipVerifyCert,
      ),
    );
    final data = _unwrap(response.data);
    if (data is! String || data.isEmpty) {
      throw GopeedException('Gopeed 未返回任务 ID');
    }
    return data;
  }

  Future<GopeedTaskStatus> taskStatus(String id) async {
    final response = await _dio.get<Map<String, dynamic>>('/tasks/$id/status');
    final data = _unwrap(response.data);
    if (data is! Map) throw GopeedException('Gopeed 任务状态格式异常');
    return GopeedTaskStatus(
      status: '${data['status'] ?? ''}',
      downloaded: _asInt(data['downloaded']),
      total: _asInt(data['total']),
      speed: _asInt(data['speed']),
    );
  }

  /// 任务失败的具体原因。Gopeed 把错误挂在任务对象上，状态接口里没有，
  /// 失败时补一次查询，让用户看到「证书错误 / 403 / 磁盘满」而不是统一一句失败。
  Future<String?> taskError(String id) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/tasks/$id');
      final data = _unwrap(response.data);
      if (data is! Map) return null;
      final raw = data['errors'] ?? data['error'];
      final messages = <String>[];
      if (raw is Iterable) {
        for (final item in raw) {
          final text = item is Map ? '${item['message'] ?? ''}' : '$item';
          if (text.trim().isNotEmpty && text != 'null') messages.add(text.trim());
        }
      } else {
        final text = '$raw';
        if (text.trim().isNotEmpty && text != 'null') messages.add(text.trim());
      }
      return messages.isEmpty ? null : messages.join('；');
    } catch (_) {
      return null;
    }
  }

  Future<void> pause(String id) => _put('/tasks/$id/pause');
  Future<void> resume(String id) => _put('/tasks/$id/continue');

  Future<void> remove(String id) async {
    await _dio.delete<Map<String, dynamic>>(
      '/tasks/$id',
      queryParameters: {'force': true},
    );
  }

  Future<Map<String, dynamic>> _config() async {
    final response = await _dio.get<Map<String, dynamic>>('/config');
    final data = _unwrap(response.data);
    if (data is! Map) throw GopeedException('Gopeed 配置格式异常');
    return Map<String, dynamic>.from(data);
  }

  /// 下发运行期配置：并发上限 + 关闭 BT 做种。
  Future<void> applyRuntimeConfig({required int maxRunning}) async {
    final data = await _config();
    data['maxRunning'] = maxRunning.clamp(1, 8);
    final protocols = Map<String, dynamic>.from(
      (data['protocolConfig'] as Map?) ?? const {},
    );
    final bt = Map<String, dynamic>.from((protocols['bt'] as Map?) ?? const {});
    bt['seedKeep'] = false;
    bt['seedRatio'] = 0;
    bt['seedTime'] = 1;
    protocols['bt'] = bt;
    data['protocolConfig'] = protocols;
    await _dio.put<Map<String, dynamic>>('/config', data: data);
  }

  /// 设置页修改并发上限后立即生效。
  /// 引擎只在任务结束时补位，因此这里按空位主动唤醒 wait 任务；
  /// 调小时不打断正在下载的任务。
  Future<int?> applyMaxRunning(int maxRunning) async {
    if (!_started) return null;
    final value = maxRunning.clamp(1, 8);
    final data = await _config();
    data['maxRunning'] = value;
    await _dio.put<Map<String, dynamic>>('/config', data: data);

    final all = await tasks();
    var running = 0;
    final waiting = <String>[];
    for (final task in all) {
      final status = '${task['status'] ?? ''}';
      if (status == 'running') {
        running++;
      } else if (status == 'wait') {
        final id = '${task['id'] ?? ''}';
        if (id.isNotEmpty) waiting.add(id);
      }
    }
    var free = value - running;
    for (final id in waiting) {
      if (free <= 0) break;
      try {
        await resume(id);
      } catch (_) {}
      free--;
    }
    return value;
  }

  Future<List<Map<String, dynamic>>> tasks() async {
    final response = await _dio.get<Map<String, dynamic>>('/tasks');
    final data = _unwrap(response.data);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// 设置页诊断信息：只暴露本机端口和任务计数，不暴露 API Token。
  Future<GopeedRuntimeStatus> runtimeStatus() async {
    if (!_started || _port == null) return const GopeedRuntimeStatus.stopped();
    var maxRunning = 0;
    try {
      final config = await _config();
      maxRunning = _asInt(config['maxRunning']);
    } catch (_) {}
    final all = await tasks();
    var running = 0;
    var waiting = 0;
    var paused = 0;
    var completed = 0;
    var failed = 0;
    for (final task in all) {
      switch ('${task['status'] ?? ''}') {
        case 'running':
          running++;
        case 'wait' || 'ready':
          waiting++;
        case 'pause':
          paused++;
        case 'done':
          completed++;
        case 'error':
          failed++;
      }
    }
    return GopeedRuntimeStatus(
      started: true,
      port: _port,
      maxRunning: maxRunning,
      total: all.length,
      running: running,
      waiting: waiting,
      paused: paused,
      completed: completed,
      failed: failed,
    );
  }

  Future<void> _put(String path) async {
    final response = await _dio.put<Map<String, dynamic>>(path);
    final data = _unwrap(response.data);
    if (data != null && data is Map && data['error'] != null) {
      throw GopeedException('${data['error']}');
    }
  }

  dynamic _unwrap(dynamic body) {
    if (body is! Map) throw GopeedException('Gopeed 响应格式异常');
    final code = _asInt(body['code']);
    if (code != 0) {
      throw GopeedException('${body['msg'] ?? 'Gopeed 请求失败'}');
    }
    return body['data'];
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  static String _randomToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return bytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
  }

  static DynamicLibrary? _lib;
  static _GopeedStartDart? _startNative;
  static _GopeedStopNative? _stopNative;
  static _GopeedLastErrorNative? _lastErrorNative;
  static _GopeedFreeNative? _freeNative;

  static const String _windowsLibraryName = 'libgopeed.dll';

  /// 内核 DLL 的加载路径：优先用 exe 同目录的绝对路径。
  ///
  /// 裸文件名会走系统搜索顺序，可能被 PATH 上的同名 DLL 抢先命中；安装包
  /// 升级后旧副本还残留在别处时，就会加载到不兼容的内核。
  @visibleForTesting
  static String windowsLibraryPathFrom(String executablePath) {
    if (executablePath.isEmpty) return _windowsLibraryName;
    // 路径风格固定为 windows，测试在 Linux 上也能得到一致结果。
    final context = p.Context(style: p.Style.windows);
    return context.joinAll([context.dirname(executablePath), _windowsLibraryName]);
  }

  static void _ensureWindowsBindings() {
    if (_lib != null) return;
    final candidates = <String>[
      windowsLibraryPathFrom(Platform.resolvedExecutable),
      _windowsLibraryName,
    ];
    DynamicLibrary? lib;
    Object? lastError;
    for (final candidate in candidates) {
      try {
        lib = DynamicLibrary.open(candidate);
        break;
      } catch (error) {
        lastError = error;
      }
    }
    if (lib == null) {
      throw GopeedException(
        '未能加载下载内核 $_windowsLibraryName（$lastError）。'
        '请按官方安装包重新安装云析，或检查杀毒软件是否隔离了安装目录下的该文件。',
      );
    }
    try {
      _startNative = lib.lookupFunction<_GopeedStartC, _GopeedStartDart>(
        'GopeedStart',
      );
      _stopNative = lib.lookupFunction<Void Function(), void Function()>(
        'GopeedStop',
      );
      _lastErrorNative = lib
          .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
            'GopeedLastError',
          );
      _freeNative = lib
          .lookupFunction<
            Void Function(Pointer<Utf8>),
            void Function(Pointer<Utf8>)
          >('GopeedFree');
    } catch (error) {
      // 导出符号缺失说明内核版本不匹配，不要留下半初始化的静态状态。
      _startNative = null;
      _stopNative = null;
      _lastErrorNative = null;
      _freeNative = null;
      throw GopeedException('下载内核版本不匹配（$error），请重新安装云析。');
    }
    _lib = lib;
  }

  static int _startWindows(String config) {
    _ensureWindowsBindings();
    final pointer = config.toNativeUtf8();
    try {
      final port = _startNative!(pointer);
      if (port <= 0) {
        throw GopeedException(_windowsLastError());
      }
      return port;
    } finally {
      calloc.free(pointer);
    }
  }

  /// 取内核侧错误文本；取不到时给一句可用的兜底描述。
  static String _windowsLastError() {
    try {
      final lastError = _lastErrorNative;
      final free = _freeNative;
      if (lastError == null || free == null) return 'Gopeed 内核启动失败';
      final pointer = lastError();
      if (pointer.address == 0) return 'Gopeed 内核启动失败';
      final message = pointer.toDartString();
      free(pointer);
      return message.isEmpty ? 'Gopeed 内核启动失败' : message;
    } catch (_) {
      return 'Gopeed 内核启动失败';
    }
  }

  static void _stopWindows() {
    // 内核没起来时不要再去加载 DLL：退出阶段抛异常会盖住真正的失败原因。
    if (_lib == null) return;
    try {
      _stopNative?.call();
    } catch (_) {}
  }
}

typedef _GopeedStartC = Int32 Function(Pointer<Utf8>);
typedef _GopeedStartDart = int Function(Pointer<Utf8>);
typedef _GopeedStopNative = void Function();
typedef _GopeedLastErrorNative = Pointer<Utf8> Function();
typedef _GopeedFreeNative = void Function(Pointer<Utf8>);
