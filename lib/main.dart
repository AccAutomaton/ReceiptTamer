import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'application/assistant/journal.dart';
import 'core/services/log_config.dart';
import 'core/services/log_service.dart';
import 'core/theme/app_system_ui.dart';

void main() async {
  // 确保 Flutter 绑定初始化
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化日志服务（必须在任何其他服务初始化之前）
  await logService.initialize();

  try {
    await AppSystemUi.configureForStartup(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  } catch (error, stackTrace) {
    logService.e(
      LogConfig.moduleUi,
      '系统栏 edge-to-edge 配置失败',
      error,
      stackTrace,
    );
  }

  logService.i(LogConfig.moduleApp, 'Flutter 应用启动');

  runApp(const ProviderScope(child: App()));
  unawaited(_recoverAssistantFiles());
}

Future<void> _recoverAssistantFiles() async {
  try {
    await AssistantJournal().reconcile();
  } catch (_) {
    // Preserve recovery copies until the next successful reconciliation.
    logService.w(LogConfig.moduleDb, '助手文件核对暂缓');
  }
}
