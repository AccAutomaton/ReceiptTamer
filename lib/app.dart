import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_theme.dart';

import 'application/assistant/task_hub.dart';
import 'router/app_router.dart';
import 'core/services/log_config.dart';
import 'core/services/log_service.dart';
import 'core/theme/app_design_tokens.dart';
import 'core/theme/app_system_ui.dart';
import 'core/theme/app_theme.dart';
import 'data/services/share_handler_service.dart';
import 'presentation/providers/ocr_provider.dart';
import 'presentation/widgets/common/app_notice.dart';

/// The root widget of the application.
/// Wraps the app with ProviderScope for Riverpod state management.
class App extends ConsumerStatefulWidget {
  const App({super.key, this.enableBackgroundInitialization = true});

  final bool enableBackgroundInitialization;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  AppLifecycleListener? _notificationListener;
  final ShareHandlerService _shareHandlerService = ShareHandlerService();
  bool _handleNavigationNotification(NavigationNotification _) {
    // The root shell implements a two-step BACK exit. At the shell root the
    // Navigator itself cannot pop, so Android predictive back would otherwise
    // finish the activity before MainShell's PopScope sees the first press.
    unawaited(SystemNavigator.setFrameworkHandlesBack(true));
    return true;
  }

  @override
  void initState() {
    super.initState();
    logService.d(LogConfig.moduleApp, 'App initState');
    // LogService 已在 main.dart 中初始化
    // 使用 addPostFrameCallback 确保首帧渲染完成后再初始化其他服务
    if (widget.enableBackgroundInitialization) {
      _notificationListener = AppLifecycleListener(
        onResume: () =>
            unawaited(TaskHub.instance.refreshNotificationPermission()),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _delayedInitialize();
      });
    }
  }

  Future<void> _delayedInitialize() async {
    // 首帧已渲染完成，现在可以安全地进行后台初始化
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    _preloadLocalModelIfNeeded();
    unawaited(_initializeTasks());

    // 初始化分享处理器
    await Future.delayed(const Duration(milliseconds: 200));
    _initializeShareHandler();
  }

  Future<void> _initializeTasks() async {
    try {
      await TaskHub.instance.initialize(() {
        if (!mounted) return;
        final router = ref.read(routerProvider);
        final current = router.routerDelegate.currentConfiguration.uri.path;
        // Never discard an editing route or an external share.
        if (const {'/', '/orders', '/invoices', '/export'}.contains(current) &&
            !router.canPop()) {
          router.go('/assistant');
        }
      });
    } catch (_) {
      logService.w(LogConfig.moduleApp, '助手通知暂不可用');
    }
  }

  void _preloadLocalModelIfNeeded() {
    unawaited(
      Future(() async {
        try {
          final llmService = ref.read(ocrServiceProvider).llmService;
          final started =
              await llmService?.preloadIfConfiguredLocalModel() ?? false;
          if (started) {
            logService.i(LogConfig.moduleApp, '本地模型预加载已启动');
          }
        } catch (e, stackTrace) {
          logService.e(LogConfig.moduleApp, '本地模型预加载失败', e, stackTrace);
        }
      }),
    );
  }

  Future<void> _initializeShareHandler() async {
    if (!mounted) return;
    try {
      await _shareHandlerService.initialize(onIncoming: _onSharedMedia);
    } catch (_) {
      logService.w(LogConfig.moduleShare, '暂时无法读取分享待办');
    }
  }

  void _onSharedMedia(List<SharedMediaItem> incoming, int failed) {
    if (!mounted) return;
    final received = incoming.length;
    final router = ref.read(routerProvider);
    final path = router.state.matchedLocation;
    final onQueue = path == '/share';
    final toAssistant =
        received > 0 && !onQueue && _shareHandlerService.preferAssistant.value;
    final open =
        received > 0 &&
        !onQueue &&
        !router.canPop() &&
        const {
          '/',
          '/orders',
          '/assistant',
          '/invoices',
          '/export',
        }.contains(path);
    if (toAssistant) {
      // Keep an editor or dialog in place. The draft can be picked up when
      // the user returns to the assistant, even if its tab has never opened.
      _shareHandlerService.assistantShares.add(incoming);
      if (open && path != '/assistant') router.go('/assistant');
    } else if (open) {
      unawaited(router.push<void>('/share', extra: incoming));
    }
    if (failed == 0 && (open || onQueue)) return;
    final message = [
      if (!open && toAssistant)
        '分享文件已放入助手草稿'
      else if (received > 0 && !open && !onQueue)
        '已收到 $received 个文件，可从首页加号继续导入',
      if (failed > 0) '有 $failed 个文件无法读取，请检查原件或重新分享',
    ].join('。');
    void notify() {
      if (!mounted) return;
      final overlay = router.routerDelegate.navigatorKey.currentState?.overlay;
      if (overlay == null || message.isEmpty) return;
      AppNotice.showOnOverlay(
        overlay,
        message,
        tone: failed == 0 ? AppNoticeTone.info : AppNoticeTone.warning,
        duration: const Duration(seconds: 5),
      );
    }

    if (open) {
      WidgetsBinding.instance.addPostFrameCallback((_) => notify());
    } else {
      notify();
    }
  }

  @override
  void dispose() {
    logService.d(LogConfig.moduleApp, 'App dispose');
    _notificationListener?.dispose();
    if (widget.enableBackgroundInitialization) _shareHandlerService.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'ReceiptTamer',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      routerConfig: router,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        key: const ValueKey('app_system_ui'),
        value: AppSystemUi.overlayStyleFor(Theme.of(context).brightness),
        child: AppTypography.applyUiTextSize(
          context: context,
          child: HyperTheme(child: child ?? const SizedBox.shrink()),
        ),
      ),
      onNavigationNotification: _handleNavigationNotification,
      // 本地化配置 - 支持中文
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('zh', 'CN'), // 中文（简体）
        Locale('zh', 'TW'), // 中文（繁体）
        Locale('en', 'US'), // 英文（备用）
      ],
      locale: const Locale('zh', 'CN'), // 默认中文
    );
  }
}
