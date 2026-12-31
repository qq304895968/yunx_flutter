/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yunx/data/log/app_log.dart';

void main() {
  test('崩溃日志写入、读取并清空', () async {
    final dir = await Directory.systemTemp.createTemp('yunx-log-test');
    addTearDown(() => dir.delete(recursive: true));
    await AppLog.instance.init(directory: dir);
    AppLog.instance.error(
      '测试崩溃',
      error: StateError('boom'),
      stack: StackTrace.current,
    );

    final text = await AppLog.instance.readAll();
    expect(text, contains('测试崩溃'));
    expect(text, contains('boom'));
    expect(text, contains('yunx.log'));

    await AppLog.instance.clear();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final cleared = await AppLog.instance.readAll();
    expect(cleared, contains('日志已清空'));
  });

  group('日志裁剪', () {
    test('按字节切分时回退到整行起点，不留半个 UTF-8 序列', () {
      final line = utf8.encode('[INFO] 中文日志内容一句话\n');
      final bytes = <int>[for (var i = 0; i < 200; i++) ...line];
      final kept = AppLog.trimTail(bytes, 100);
      expect(kept.length, lessThanOrEqualTo(100 + line.length));
      expect(kept.length % line.length, 0);
      expect(() => utf8.decode(kept), returnsNormally);
      expect(utf8.decode(kept).startsWith('['), isTrue);
    });

    test('尾部不足一行时原样保留', () {
      final bytes = utf8.encode('未完成的一行中文日志');
      final kept = AppLog.trimTail(bytes, 3);
      expect(() => utf8.decode(kept), returnsNormally);
      expect(utf8.decode(kept), '未完成的一行中文日志');
    });

    test('未超过上限不改动', () {
      final bytes = utf8.encode('short\n');
      expect(AppLog.trimTail(bytes, 1024), bytes);
    });
  });

  test('收集日志文件：包含 .log/.txt 并按修改时间倒序', () {
    final dir = Directory.systemTemp.createTempSync('yunx-log-files');
    addTearDown(() => dir.deleteSync(recursive: true));
    File(p.join(dir.path, 'old.log'))
      ..writeAsStringSync('old')
      ..setLastModifiedSync(DateTime(2026, 1, 1));
    File(p.join(dir.path, 'new.log'))
      ..writeAsStringSync('new')
      ..setLastModifiedSync(DateTime(2026, 6, 1));
    File(p.join(dir.path, 'crash_20260601.txt'))
      ..writeAsStringSync('crash')
      ..setLastModifiedSync(DateTime(2026, 5, 1));
    File(p.join(dir.path, 'readme.md')).writeAsStringSync('ignore me');

    final names = AppLog.collectLogFiles([dir]).map((e) => p.basename(e.path));
    expect(
      names,
      orderedEquals(['new.log', 'crash_20260601.txt', 'old.log']),
    );
  });

  test('原生崩溃目录只在 Windows 上推导', () {
    final env = {'LOCALAPPDATA': r'C:\Users\me\AppData\Local'};
    final windows = AppLog.nativeLogDirectoryFrom(
      env,
      isWindows: true,
    );
    expect(windows?.path, r'C:\Users\me\AppData\Local\YunX\crash');
    expect(AppLog.nativeLogDirectoryFrom(env, isWindows: false), isNull);
    expect(
      AppLog.nativeLogDirectoryFrom(const {}, isWindows: true),
      isNull,
    );
  });
}
