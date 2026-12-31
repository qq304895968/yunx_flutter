/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/features/startup/startup_error_page.dart';

void main() {
  Future<void> pumpError(WidgetTester tester, Object error) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(StartupErrorApp(error: error, stack: null));
    await tester.pump();
  }

  testWidgets('启动失败时渲染错误页而不是空白窗口', (tester) async {
    await pumpError(tester, StateError('数据库文件无法打开'));

    expect(find.text('云析没能启动'), findsOneWidget);
    expect(find.textContaining('数据库文件无法打开'), findsOneWidget);
    // 日志目录不可用时要给出替代说明。
    expect(find.textContaining('日志文件未能打开'), findsOneWidget);
  });

  testWidgets('提供复制、打开目录与退出三个出口', (tester) async {
    await pumpError(tester, Exception('下载内核缺失'));

    expect(find.text('复制诊断信息'), findsOneWidget);
    expect(find.text('打开日志目录'), findsOneWidget);
    expect(find.text('退出应用'), findsOneWidget);
  });
}
