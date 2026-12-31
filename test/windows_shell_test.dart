/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/data/system/windows_shell.dart';

void main() {
  group('UTF-16 编码', () {
    test('ASCII 写低位字节并以 NUL 结尾', () {
      expect(WindowsShell.encodeUtf16Z('Ab'), [
        0x41,
        0x00,
        0x62,
        0x00,
        0x00,
        0x00,
      ]);
    });

    test('中文按小端 UTF-16 编码', () {
      final bytes = WindowsShell.encodeUtf16Z('析');
      expect(bytes.length, 4);
      final unit = bytes[0] | (bytes[1] << 8);
      expect(String.fromCharCode(unit), '析');
    });

    test('代理对原样保留', () {
      final bytes = WindowsShell.encodeUtf16Z('\u{1F600}');
      // 一个 emoji = 2 个代码单元 + 结束符 = 6 字节。
      expect(bytes.length, 6);
      final high = bytes[0] | (bytes[1] << 8);
      final low = bytes[2] | (bytes[3] << 8);
      expect(String.fromCharCode(high, low), '\u{1F600}');
    });

    test('空串只留结束符', () {
      expect(WindowsShell.encodeUtf16Z(''), [0, 0]);
    });
  });

  group('资源管理器参数', () {
    test('带空格路径只引住路径本身', () {
      expect(
        WindowsShell.explorerSelectArguments(r'C:\我的 下载\a b.mp4'),
        r'/select,"C:\我的 下载\a b.mp4"',
      );
    });

    test('去掉引号与控制字符', () {
      expect(
        WindowsShell.explorerSelectArguments('"C:\\x"\\a1.txt'),
        r'/select,"C:\x\a1.txt"',
      );
      expect(
        WindowsShell.explorerSelectArguments('C:\\a\u0009b.txt'),
        r'/select,"C:\ab.txt"',
      );
    });

    test('空路径返回空参数', () {
      expect(WindowsShell.explorerSelectArguments('   '), isEmpty);
    });

    test('explorer 路径取自 SystemRoot，缺失时退回裸文件名', () {
      expect(
        WindowsShell.explorerPathFrom(const {'SystemRoot': r'C:\Windows'}),
        r'C:\Windows\explorer.exe',
      );
      expect(
        WindowsShell.explorerPathFrom(const {'WINDIR': r'D:\Win'}),
        r'D:\Win\explorer.exe',
      );
      expect(WindowsShell.explorerPathFrom(const {}), 'explorer.exe');
    });
  });

  test('WebView2 目录固定在当前用户目录', () {
    expect(
      WindowsShell.webViewDataFolderFrom(const {
        'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
      }),
      r'C:\Users\me\AppData\Local\YunX\WebView2',
    );
    expect(WindowsShell.webViewDataFolderFrom(const {}), isEmpty);
    expect(
      WindowsShell.webViewDataFolderFrom(const {'LOCALAPPDATA': '  '}),
      isEmpty,
    );
  });
}
