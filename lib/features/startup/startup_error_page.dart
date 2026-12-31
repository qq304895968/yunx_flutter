/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_shapes.dart';
import '../../app/theme/app_theme.dart';
import '../../core/constants.dart';
import '../../core/platform.dart';
import '../../data/log/app_log.dart';
import '../../data/system/windows_shell.dart';
import '../../ui/snackbar.dart';

/// 启动阶段的兜底页面。
///
/// `main()` 里的初始化（数据库、内核、播放器）一旦抛异常，原先只写日志、
/// 不 `runApp`：桌面端会留下一个永远黑屏、只能靠任务管理器结束的窗口。
/// 这里把异常直接显示出来，并提供「复制诊断信息 / 打开日志目录」，
/// 用户不用碰命令行就能把现场发给开发者。
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error, this.stack});

  final Object error;
  final StackTrace? stack;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppInfo.displayName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness: Brightness.light),
      darkTheme: buildTheme(brightness: Brightness.dark),
      home: StartupErrorPage(error: error, stack: stack),
    );
  }
}

class StartupErrorPage extends StatelessWidget {
  const StartupErrorPage({super.key, required this.error, this.stack});

  final Object error;
  final StackTrace? stack;

  String get _logHint {
    final directory = AppLog.instance.directory?.path;
    return directory == null || directory.isEmpty
        ? '日志文件未能打开，请检查磁盘空间与目录权限。'
        : '日志目录：$directory';
  }

  String get _diagnostics =>
      '${AppInfo.displayName} ${AppInfo.version} (${AppInfo.buildNumber})\n'
      '错误：$error\n'
      '${stack ?? ''}\n'
      '$_logHint';

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: _diagnostics));
    if (!context.mounted) return;
    showYunxSnackBar(context, '诊断信息已复制');
  }

  Future<void> _openLogs(BuildContext context) async {
    final directory = AppLog.instance.directory?.path ?? '';
    if (directory.isEmpty) {
      if (!context.mounted) return;
      showYunxSnackBar(context, '日志目录不可用');
      return;
    }
    if (AppPlatform.isWindows && WindowsShell.open(directory)) return;
    final command = Platform.isWindows
        ? 'explorer.exe'
        : Platform.isMacOS
        ? 'open'
        : 'xdg-open';
    try {
      await Process.start(command, [
        directory,
      ], mode: ProcessStartMode.detached);
    } catch (_) {
      if (!context.mounted) return;
      showYunxSnackBar(context, '无法打开日志目录');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 40,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  '云析没能启动',
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  '初始化过程中出现异常。可以先复制下面的诊断信息反馈给开发者；'
                  '如果反复出现，请重新安装或清理杀毒软件误删的运行库。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: AppShapes.of(context).medium,
                  ),
                  child: SelectableText(
                    '$error\n$_logHint',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _copy(context),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制诊断信息'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _openLogs(context),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('打开日志目录'),
                    ),
                    TextButton(
                      onPressed: SystemNavigator.pop,
                      child: const Text('退出应用'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
