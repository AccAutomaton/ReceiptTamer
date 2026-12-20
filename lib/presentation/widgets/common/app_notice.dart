import 'dart:async';

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';

import '../../../core/theme/app_design_tokens.dart';
import 'glass_surface.dart';

/// Visual semantics for the shared top-of-screen notice.
enum AppNoticeTone { info, success, warning, error, linkage }

/// A handle that only dismisses the notice created by the corresponding call.
class AppNoticeHandle {
  const AppNoticeHandle._(this._dismiss);

  final VoidCallback _dismiss;

  void dismiss() => _dismiss();
}

/// Shows one consistent, transient notice above the current route.
///
/// A new notice replaces the currently visible one. This mirrors the existing
/// reimbursement linkage feedback and prevents old messages from queuing after
/// the user has already moved on to a different operation.
class AppNotice {
  const AppNotice._();

  static const Duration defaultDuration = Duration(seconds: 4);
  static const Duration linkageDuration = Duration(milliseconds: 1800);
  static const Duration actionableDuration = Duration(seconds: 4);

  static Object? _activeToken;
  static VoidCallback? _activeRemoval;
  static bool _hasAction = false;

  /// 保留仍可操作的通知，避免新页面的工具栏被上一步的反馈占用。
  static void dismissPassive() {
    if (!_hasAction) dismiss();
  }

  static AppNoticeHandle show(
    BuildContext context,
    String message, {
    AppNoticeTone tone = AppNoticeTone.info,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => _showOnOverlay(
    context.mounted ? Overlay.maybeOf(context, rootOverlay: true) : null,
    message,
    actionRoute: actionLabel != null && context.mounted
        ? ModalRoute.of(context)
        : null,
    tone: tone,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  /// Shows a notice in an already resolved overlay.
  ///
  /// Use this after the originating route has been popped and only its
  /// navigator remains alive; an [OverlayState.context] cannot discover the
  /// overlay that it owns through [Overlay.maybeOf].
  static AppNoticeHandle showOnOverlay(
    OverlayState overlay,
    String message, {
    AppNoticeTone tone = AppNoticeTone.info,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => _showOnOverlay(
    overlay.mounted ? overlay : null,
    message,
    tone: tone,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  static AppNoticeHandle _showOnOverlay(
    OverlayState? overlay,
    String message, {
    required AppNoticeTone tone,
    ModalRoute<dynamic>? actionRoute,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) {
    assert(
      actionLabel == null || onAction != null,
      'An AppNotice action label requires an action callback.',
    );

    final normalizedMessage = message.trim();
    if (normalizedMessage.isEmpty) {
      dismiss();
      return const AppNoticeHandle._(_noop);
    }
    if (overlay == null) return const AppNoticeHandle._(_noop);

    dismiss();

    final token = Object();
    late final OverlayEntry entry;
    var disposed = false;

    void removeEntry() {
      if (disposed) return;
      disposed = true;
      if (_activeToken == token) {
        _activeToken = null;
        _activeRemoval = null;
        _hasAction = false;
      }
      entry.remove();
      entry.dispose();
    }

    entry = OverlayEntry(
      builder: (context) => _AppNoticeOverlay(
        message: normalizedMessage,
        tone: tone,
        duration:
            duration ??
            (actionLabel == null ? defaultDuration : actionableDuration),
        actionLabel: actionLabel,
        onAction: onAction,
        noticeKey: noticeKey,
        onDismissed: removeEntry,
        onUnmounted: () {
          scheduleMicrotask(() {
            if (!disposed && !entry.mounted) removeEntry();
          });
        },
      ),
    );
    _activeToken = token;
    _activeRemoval = removeEntry;
    _hasAction = actionLabel != null;
    overlay.insert(entry);
    if (actionRoute != null) _dismissOnExit(actionRoute, token);

    return AppNoticeHandle._(() {
      if (_activeToken == token || entry.mounted) removeEntry();
    });
  }

  // 只保留令牌，避免已结束的通知随路由长期持有页面和回调。
  static void _dismissOnExit(ModalRoute<dynamic> route, Object token) {
    unawaited(
      route.popped.then<void>((_) {
        if (_activeToken == token) dismiss();
      }),
    );
  }

  static AppNoticeHandle info(
    BuildContext context,
    String message, {
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => show(
    context,
    message,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  static AppNoticeHandle success(
    BuildContext context,
    String message, {
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => show(
    context,
    message,
    tone: AppNoticeTone.success,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  static AppNoticeHandle warning(
    BuildContext context,
    String message, {
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => show(
    context,
    message,
    tone: AppNoticeTone.warning,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  static AppNoticeHandle error(
    BuildContext context,
    String message, {
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    Key? noticeKey,
  }) => show(
    context,
    message,
    tone: AppNoticeTone.error,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    noticeKey: noticeKey,
  );

  static void dismiss() {
    final remove = _activeRemoval;
    _activeRemoval = null;
    _activeToken = null;
    _hasAction = false;
    remove?.call();
  }

  static void _noop() {}
}

/// 只在打开新内容时清理，保存后返回仍需展示操作结果。
class AppNoticeObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) AppNotice.dismissPassive();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) AppNotice.dismissPassive();
  }
}

class _AppNoticeOverlay extends StatefulWidget {
  const _AppNoticeOverlay({
    required this.message,
    required this.tone,
    required this.duration,
    required this.onDismissed,
    required this.onUnmounted,
    this.actionLabel,
    this.onAction,
    this.noticeKey,
  });

  final String message;
  final AppNoticeTone tone;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? noticeKey;
  final VoidCallback onDismissed;
  final VoidCallback onUnmounted;

  @override
  State<_AppNoticeOverlay> createState() => _AppNoticeOverlayState();
}

class _AppNoticeOverlayState extends State<_AppNoticeOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.curve,
    reverseCurve: Curves.easeInCubic,
  );
  late final Animation<Offset> _offset = Tween<Offset>(
    begin: const Offset(0, -0.22),
    end: Offset.zero,
  ).animate(_opacity);
  Timer? _holdTimer;
  bool _started = false;
  bool _dismissing = false;
  bool _actionInvoked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    final animationDuration = AppMotion.adaptive(context, AppMotion.standard);
    _controller
      ..duration = animationDuration
      ..reverseDuration = animationDuration
      ..forward();
    _scheduleDismiss();
  }

  void _scheduleDismiss() {
    if (_dismissing) return;
    _holdTimer?.cancel();
    _holdTimer = Timer(widget.duration, () => unawaited(_dismiss()));
  }

  Future<void> _dismiss() async {
    if (!mounted || _dismissing) return;
    _dismissing = true;
    _holdTimer?.cancel();
    try {
      await _controller.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) widget.onDismissed();
  }

  void _runAction() {
    if (_actionInvoked || _dismissing) return;
    _actionInvoked = true;
    try {
      widget.onAction?.call();
    } finally {
      unawaited(_dismiss());
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _controller.dispose();
    widget.onUnmounted();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final viewPadding = media.viewPadding;
    final accent = _accentColor(context, widget.tone);
    final action = widget.actionLabel;
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: AppPalette.textPrimaryFor(context),
      fontWeight: FontWeight.w500,
    );
    final badge = MiuixSurface(
      color: accent.withValues(alpha: .12),
      cornerRadius: 18,
      child: SizedBox.square(
        dimension: 32,
        child: Center(
          child: HyperIcon(_iconFor(widget.tone), size: 19, color: accent),
        ),
      ),
    );
    final label = MiuixText(widget.message, style: style, color: style.color);
    final button = action == null
        ? null
        : HyperAction(
            tone: HyperTone.text,
            onPressed: _runAction,
            foregroundColor: accent,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(action),
          );
    final width = media.size.width - viewPadding.horizontal;
    final panelWidth = (width - 2 * AppSpacing.page).clamp(1.0, 360.0);
    final measure = TextPainter(
      text: TextSpan(text: widget.message, style: style),
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
    )..layout(maxWidth: (panelWidth - 72).clamp(1, double.infinity));
    final messageHeight = measure.height;
    final noticeWidth = button == null ? measure.width + 72 : panelWidth;
    measure.dispose();
    // Leave room on either side for the back button or a pair of tools.
    // Longer messages move below the bar, keeping its controls visible.
    const tools = AppSpacing.page + 48 * 2 + 6 + 6;
    final below = width - noticeWidth < 2 * tools;
    final top =
        viewPadding.top +
        6 +
        (below ? const HyperBar().preferredSize.height : 0);
    return Positioned(
      top: top,
      left: viewPadding.left + AppSpacing.page,
      right: viewPadding.right + AppSpacing.page,
      child: FadeTransition(
        opacity: _opacity,
        child: SlideTransition(
          position: _offset,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: panelWidth,
                maxHeight: media.size.height * .54,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  // Only scrollable notices and actions need to consume taps.
                  final scroll = messageHeight + 26 >= box.maxHeight;
                  final message = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      badge,
                      const SizedBox(width: 10),
                      Flexible(child: label),
                    ],
                  );
                  return IgnorePointer(
                    ignoring: button == null && !scroll,
                    child: Listener(
                      onPointerDown: (_) => _holdTimer?.cancel(),
                      onPointerUp: (_) => _scheduleDismiss(),
                      onPointerCancel: (_) => _scheduleDismiss(),
                      child: Semantics(
                        liveRegion: true,
                        container: true,
                        child: GlassSurface(
                          key: widget.noticeKey ?? const ValueKey('app-notice'),
                          preset: GlassSurfacePreset.floating,
                          fillColor: AppGlassTokens.sheetFillFor(context),
                          borderRadius: BorderRadius.circular(27),
                          blurSigma: 10,
                          child: SingleChildScrollView(
                            primary: false,
                            padding: EdgeInsets.fromLTRB(
                              11,
                              button == null ? 11 : 6,
                              button == null ? 18 : 10,
                              button == null ? 11 : 6,
                            ),
                            child: button == null
                                ? message
                                : Wrap(
                                    spacing: 6,
                                    alignment: WrapAlignment.end,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [message, button],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _accentColor(BuildContext context, AppNoticeTone tone) =>
      switch (tone) {
        AppNoticeTone.info => AppPalette.actionSecondaryFor(context),
        AppNoticeTone.success =>
          AppPalette.isDark(context)
              ? Theme.of(context).colorScheme.primary
              : AppPalette.successMuted,
        AppNoticeTone.warning =>
          AppPalette.isDark(context)
              ? Theme.of(context).colorScheme.tertiary
              : AppPalette.warningMuted,
        AppNoticeTone.error => Theme.of(context).colorScheme.error,
        AppNoticeTone.linkage => AppPalette.textSecondaryFor(context),
      };

  IconData _iconFor(AppNoticeTone tone) => switch (tone) {
    AppNoticeTone.info => Icons.info_outline_rounded,
    AppNoticeTone.success => Icons.check_circle_outline_rounded,
    AppNoticeTone.warning => Icons.warning_amber_rounded,
    AppNoticeTone.error => Icons.error_outline_rounded,
    AppNoticeTone.linkage => Icons.link_rounded,
  };
}
