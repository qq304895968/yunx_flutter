/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/data/download/download_path_policy.dart';

void main() {
  test('相对路径保持目录结构', () {
    final path = DownloadPathPolicy.splitRelative('相册/2024/a.jpg');
    expect(path.directory, '相册/2024');
    expect(path.fileName, 'a.jpg');
    expect(path.relativePath, '相册/2024/a.jpg');
  });

  test('绝对路径与目录穿越退化为单文件名', () {
    final absolute = DownloadPathPolicy.splitRelative('/etc/passwd');
    expect(absolute.directory, isEmpty);
    expect(absolute.fileName, 'passwd');

    final traversal = DownloadPathPolicy.splitRelative('../../a.apk');
    expect(traversal.directory, isEmpty);
    expect(traversal.fileName, 'a.apk');
    expect(traversal.relativePath, isNot(contains('..')));
  });

  test('尾部斜杠保留目录并给文件名兜底', () {
    final path = DownloadPathPolicy.splitRelative('相册/子目录/');
    expect(path.directory, '相册/子目录');
    expect(path.fileName, '下载文件');
  });

  test('非法字符逐段清洗', () {
    final path = DownloadPathPolicy.splitRelative('a:b/2024*01/c?.txt');
    expect(path.directory, 'a_b/2024_01');
    expect(path.fileName, 'c_.txt');
  });

  test('超长文件名保留扩展名', () {
    final name = '${'a' * 200}.mp4';
    final path = DownloadPathPolicy.splitRelative(name);
    expect(path.fileName.length, DownloadPathPolicy.maxNameLength);
    expect(path.fileName.endsWith('.mp4'), isTrue);
  });

  test('目录深度有上限', () {
    final segments = [for (var i = 0; i < 40; i++) 'd$i'];
    final path = DownloadPathPolicy.splitRelative(
      '${segments.join('/')}/a.txt',
    );
    expect(path.directory.split('/').length, DownloadPathPolicy.maxDepth);
    expect(path.fileName, 'a.txt');
  });

  test('带盘符的绝对路径退化为单文件名', () {
    final path = DownloadPathPolicy.splitRelative(r'C:\Users\a\movie.mp4');
    expect(path.directory, isEmpty);
    expect(path.fileName, 'movie.mp4');

    final unc = DownloadPathPolicy.splitRelative('//server/share/a.zip');
    expect(unc.directory, isEmpty);
    expect(unc.fileName, 'a.zip');
  });

  group('Windows 文件名', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('保留设备名加前缀，普通名字不变', () {
      expect(DownloadPathPolicy.sanitizeName('CON.txt'), '_CON.txt');
      expect(DownloadPathPolicy.sanitizeName('nul'), '_nul');
      expect(DownloadPathPolicy.sanitizeName('COM1.mkv'), '_COM1.mkv');
      expect(DownloadPathPolicy.sanitizeName('LPT9'), '_LPT9');
      expect(DownloadPathPolicy.sanitizeName('cone.txt'), 'cone.txt');
      expect(DownloadPathPolicy.sanitizeName('COM10.txt'), 'COM10.txt');
    });

    test('去掉结尾的点与空格', () {
      expect(DownloadPathPolicy.sanitizeName('archive.'), 'archive');
      expect(DownloadPathPolicy.sanitizeName('video.mp4  '), 'video.mp4');
      expect(DownloadPathPolicy.sanitizeName('...'), '下载文件');
    });

    test('超长名截断后仍不以点结尾', () {
      final name = DownloadPathPolicy.sanitizeName('${'a' * 119}.   ');
      expect(name.length, lessThanOrEqualTo(DownloadPathPolicy.maxNameLength));
      expect(RegExp(r'[ .]$').hasMatch(name), isFalse);
    });

    test('目录段同样清洗', () {
      final path = DownloadPathPolicy.splitRelative('nul/子目录./a.mp4');
      expect(path.directory, '_nul/子目录');
      expect(path.fileName, 'a.mp4');
    });
  });

  test('非 Windows 平台不改名字', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(DownloadPathPolicy.sanitizeName('CON.txt'), 'CON.txt');
    expect(DownloadPathPolicy.sanitizeName('archive.'), 'archive.');
  });
}
