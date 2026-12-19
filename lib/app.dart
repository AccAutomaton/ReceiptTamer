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

/// The root widget of the application.
/// Wraps the app with ProviderScope for Riverpod state management.
class App extends ConsumerStatefulWidget {
  const App({super.key, this.enableBackgroundInitialization = true});

  final bool enableBackgroundInitialization;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  final ShareHandlerService _shareHandlerService = ShareHandlerService();
  bool _initialized = false;
  bool _navigating = false;

  /// 不需要自动导航到分享页面的路由
  static const _skipAutoNavigateRoutes = {
    '/share',
    '/orders/new',
    '/invoices/new',
  };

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
    if (_initialized) return;

    try {
      logService.i(LogConfig.moduleApp, '初始化分享处理器...');
      await _shareHandlerService.initialize();
      _initialized = true;

      // Listen for shared media events
      _shareHandlerService.sharedMediaNotifier.addListener(_onSharedMedia);

      // Check if there's already pending shared media (app launched via share)
      _onSharedMedia();
      logService.i(LogConfig.moduleApp, '分享处理器初始化完成');
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleApp, '初始化分享处理器失败', e, stackTrace);
    }
  }

  void _onSharedMedia() {
    if (!mounted || _navigating) return;

    final sharedMedia = _shareHandlerService.sharedMediaNotifier.value;
    logService.i(
      LogConfig.moduleApp,
      'onSharedMedia 调用，hasMedia: ${sharedMedia != null && sharedMedia.isNotEmpty}',
    );

    if (sharedMedia != null && sharedMedia.isNotEmpty) {
      // 检查当前路由是否需要跳过自动导航
      final router = ref.read(routerProvider);
      final currentLocation = router.routerDelegate.currentConfiguration.uri
          .toString();
      logService.i(LogConfig.moduleApp, '当前位置: $currentLocation');

      // 如果当前已经在分享相关页面，不自动导航
      if (_skipAutoNavigateRoutes.any(
        (route) => currentLocation.startsWith(route),
      )) {
        logService.i(LogConfig.moduleApp, '跳过自动导航，已在 $currentLocation');
        return;
      }

      _navigating = true;
      // Use WidgetsBinding to ensure we're not in a build phase
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          logService.i(
            LogConfig.moduleApp,
            '导航到 /share，共 ${sharedMedia.length} 项',
          );
          router.go('/share');
        } catch (e, stackTrace) {
          logService.e(LogConfig.moduleApp, '导航到分享页面失败', e, stackTrace);
        } finally {
          _navigating = false;
        }
      });
    }
  }

  @override
  void dispose() {
    logService.d(LogConfig.moduleApp, 'App dispose');
    _shareHandlerService.sharedMediaNotifier.removeListener(_onSharedMedia);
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
