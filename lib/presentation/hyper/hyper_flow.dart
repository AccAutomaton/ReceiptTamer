import 'dart:ui' as ui;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import 'hyper_theme.dart';
import 'hyper_tooltip.dart';
import 'tab_header.dart';

/// A large-title page with an edge-to-edge scrollable below the floating bar.
/// Pass [top] to the *first* sliver only. Changing the list padding as the
/// title shrinks would move both the viewport and its scroll position.
typedef HyperContent = Widget Function(BuildContext context, double top);

class HyperFlow extends StatefulWidget {
  const HyperFlow({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.leading,
    this.background,
    this.onRefresh,
    this.pinContent = false,
    this.mainTab = false,
    this.compactControls,
  });

  final String title;
  final HyperContent content;
  final List<HyperTool> actions;
  final Widget? leading;
  final Widget? background;

  /// Reserve only the current bar height for filter rows outside the scrollable.
  final bool pinContent;
  final bool mainTab;
  final Widget? compactControls;
  final Future<void> Function()? onRefresh;

  @override
  State<HyperFlow> createState() => _HyperFlowState();
}

class _HyperFlowState extends State<HyperFlow> {
  late final _behavior = miuixScrollBehavior(
    snapOnRelease: false,
    state: widget.mainTab
        ? MiuixTopAppBarState(
            initialHeightOffsetLimit:
                TabHeader.foldedHeight - TabHeader.expandedHeight,
          )
        : null,
  );

  @override
  void dispose() {
    _behavior.state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MiuixTheme.maybeOf(context) == null) {
      return HyperTheme(child: Builder(builder: _buildPage));
    }
    return _buildPage(context);
  }

  Widget _buildPage(BuildContext context) {
    final mi = MiuixTheme.of(context);
    final system = MediaQuery.textScalerOf(context);
    final large = system.scale(34).clamp(30.0, 44.0);
    const line = 1.29;
    final compact =
        (widget.mainTab || widget.pinContent) &&
        MediaQuery.sizeOf(context).height < 590;
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final narrow = width < 350;
    final inline =
        widget.mainTab &&
        compact &&
        TabHeader.useInlineLayout(context, widget.compactControls);
    final gap = narrow || inline ? 4.0 : 8.0;
    final count = widget.actions.length;
    final actions = <Widget>[
      for (var index = 0; index < count; index++) ...[
        if (index > 0) SizedBox(width: gap),
        widget.actions[index],
      ],
      if (!widget.mainTab && !narrow && count > 0) const SizedBox(width: 6),
    ];
    // A centred title needs matching space on both sides. Allow for the
    // font's tracking as well as the gap before the first button.
    final titleClearance = widget.mainTab ? TabHeader.titleGap + 1 : 6.0;
    final end =
        MiuixTopAppBarDefaults.actionIconPadding +
        count * HyperTool.dimension +
        (count - 1) * gap +
        (widget.mainTab || narrow ? 0 : 6);
    final limit = count > 1 && widget.title.isNotEmpty
        ? ((width - 2 * (end + titleClearance)) /
                  widget.title.characters.length)
              .clamp(17.0, 24.0)
        : 24.0;
    final small = system.scale(19).clamp(17.0, limit);
    final barHeight = switch ((widget.mainTab, compact)) {
      (true, true) => TabHeader.compactHeight(context),
      (true, false) => TabHeader.expandedHeight,
      (false, true) => MiuixTopAppBarDefaults.smallTopAppBarCenterHeight,
      (false, false) =>
        MiuixTopAppBarDefaults.collapsedHeight +
            large * line +
            MiuixTopAppBarDefaults.largeTitleBottomPadding,
    };
    final top = MediaQuery.paddingOf(context).top + barHeight;
    final solid = MediaQuery.highContrastOf(context);

    final blur = !solid && !widget.pinContent;
    final band = blur
        ? MiuixGlassTopAppBarDefaults.bandBrush(mi.colors.background)
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0, solid ? .86 : .73, 1],
            colors: [
              mi.colors.background.withValues(alpha: solid ? 1 : .90),
              mi.colors.background.withValues(alpha: solid ? 1 : .74),
              mi.colors.background.withValues(alpha: 0),
            ],
          );
    final bar = ListenableBuilder(
      listenable: _behavior.state,
      builder: (context, _) {
        // The behavior reports positive scroll pixels. The glass
        // bar defaults to expecting negative offsets.
        final scrolled =
            _behavior.state.contentOffset > .5 ||
            _behavior.state.heightOffset < -.5;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (blur)
              Positioned.fill(
                bottom: -TabHeader.bandOverhang,
                child: IgnorePointer(child: _HeaderBlur(visible: scrolled)),
              ),
            if (widget.mainTab)
              TabHeader(
                title: widget.title,
                actions: actions,
                compact: compact,
                controls: widget.compactControls,
                scroll: _behavior.state,
                large: large,
                small: small,
                isContentScrolled: scrolled && (!compact || !widget.pinContent),
                band: band,
              )
            else
              MediaQuery.withNoTextScaling(
                child: MiuixTheme(
                  data: mi.copyWith(
                    textStyles: mi.textStyles.copy(
                      title1: mi.textStyles.title1.copyWith(
                        fontSize: large,
                        height: line,
                      ),
                      title3: mi.textStyles.title3.copyWith(
                        fontSize: small,
                        height: 1.25,
                      ),
                    ),
                  ),
                  child: compact
                      ? MiuixSmallTopAppBar(
                          title: widget.title,
                          color: Colors.transparent,
                          navigationIcon: widget.leading,
                          actions: actions,
                        )
                      : MiuixGlassTopAppBar(
                          isContentScrolled: scrolled,
                          // The library caches title width by string. Recreate that
                          // measurement when system typography changes at runtime.
                          key: ValueKey((
                            large,
                            small,
                            mi.fontWeightAdjustment,
                          )),
                          title: widget.title,
                          scrollBehavior: _behavior,
                          navigationIcon: widget.leading,
                          actions: actions,
                          buttonSize: 48,
                          bandBlurRadius: 0,
                          largeTitleBlurRadius:
                              MediaQuery.disableAnimationsOf(context) ? 0 : 6,
                          bandOverhang: TabHeader.bandOverhang,
                          bandBrush: band,
                        ),
                ),
              ),
          ],
        );
      },
    );
    return Material(
      color: mi.colors.background,
      child: Stack(
        children: [
          if (widget.background != null)
            Positioned.fill(child: IgnorePointer(child: widget.background!)),
          Positioned.fill(
            child: MiuixScaffold(
              containerColor: Colors.transparent,
              topBar: bar,
              content: (insets) {
                final content = NotificationListener<ScrollMetricsNotification>(
                  onNotification: (event) {
                    // A shorter list may clamp the position to the top during
                    // layout without sending another drag to the Miuix bar.
                    if ((widget.mainTab || !widget.pinContent) &&
                        event.depth == 0 &&
                        event.metrics.axis == Axis.vertical &&
                        event.metrics.extentBefore == 0) {
                      _behavior.state
                        ..contentOffset = 0
                        ..heightOffset = 0;
                    }
                    return false;
                  },
                  child: MiuixScrollBehaviorListener(
                    behavior: _behavior,
                    child: widget.content(
                      context,
                      widget.pinContent && insets.top > 0 ? insets.top : top,
                    ),
                  ),
                );
                if (widget.onRefresh == null) return content;
                return HyperRefresh(
                  onRefresh: widget.onRefresh!,
                  edgeOffset: top,
                  child: content,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Fade the filtered pixels in the backdrop's own layer. A ShaderMask around
/// BackdropFilter would put the page behind an empty intermediate layer.
class _HeaderBlur extends StatelessWidget {
  const _HeaderBlur({required this.visible});

  final bool visible;
  static final _blur = ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10);

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: AppMotion.adaptive(context, AppMotion.standard),
      builder: (context, opacity, _) {
        if (opacity == 0) return const SizedBox.shrink();
        return ClipRect(
          child: BackdropFilter(
            filter: _blur,
            child: CustomPaint(painter: _BlurMaskPainter(opacity)),
          ),
        );
      },
    );
  }
}

class _BlurMaskPainter extends CustomPainter {
  const _BlurMaskPainter(this.opacity);

  final double opacity;
  static const _mask = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, .61, .70, .78, .86, .94, 1],
    colors: [
      Color(0xFFFFFFFF),
      Color(0xFFFFFFFF),
      Color(0xDBFFFFFF),
      Color(0x80FFFFFF),
      Color(0x33FFFFFF),
      Color(0x08FFFFFF),
      Color(0x00FFFFFF),
    ],
  );

  @override
  void paint(Canvas canvas, Size size) {
    // Fill the entire clip, including its last physical pixel. An antialiased
    // rect can leave a sliver of unmasked blur at fractional device scales.
    canvas.drawPaint(
      Paint()
        ..blendMode = BlendMode.dstIn
        ..color = Colors.white.withValues(alpha: opacity)
        ..shader = _mask.createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_BlurMaskPainter oldDelegate) =>
      oldDelegate.opacity != opacity;
}

class HyperRefresh extends StatefulWidget {
  const HyperRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
  });
  final Future<void> Function() onRefresh;
  final double edgeOffset;
  final Widget child;

  @override
  State<HyperRefresh> createState() => _HyperRefreshState();
}

class _HyperRefreshState extends State<HyperRefresh> {
  bool _refreshing = false;
  var _controller = MiuixPullToRefreshController();
  int _pointers = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    if (_pointers++ != 0 || _refreshing) return;
    // Miuix cancels a pending release when tapped during the spring, and
    // leaves the header expanded. Finish that gesture without eating the tap.
    final state = _controller.refreshState;
    if (state != MiuixRefreshState.thresholdReached &&
        state != MiuixRefreshState.pulling) {
      return;
    }
    final previous = _controller;
    setState(() => _controller = MiuixPullToRefreshController());
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    if (state == MiuixRefreshState.thresholdReached) _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerUp: (_) => _pointers--,
    onPointerCancel: (_) => _pointers--,
    child: MiuixPullToRefresh(
      controller: _controller,
      isRefreshing: _refreshing,
      onRefresh: _refresh,
      contentPadding: EdgeInsets.only(top: widget.edgeOffset),
      refreshTexts: const ['下拉刷新', '松开刷新', '正在刷新', '已刷新'],
      color: AppPalette.textSecondaryFor(context),
      refreshTextStyle: Theme.of(context).textTheme.bodySmall!,
      // Ballistic overscroll can arrive after pointer-up and interrupt the
      // pull-to-refresh header while it is settling. Only actual pulls count.
      child: NotificationListener<OverscrollNotification>(
        onNotification: (event) =>
            event.depth == 0 &&
            event.dragDetails == null &&
            event.metrics.axis == Axis.vertical &&
            event.metrics.extentBefore == 0,
        child: widget.child,
      ),
    ),
  );
}

/// Exposes the whole 48dp slot to pointer and accessibility users while the
/// glass face stays compact. Tooltips belong to the app's localized overlay.
class HyperTool extends StatelessWidget {
  const HyperTool({
    super.key,
    required this.symbol,
    required this.tooltip,
    required this.onPressed,
    this.highlight = false,
    this.persistent = false,
  });

  static const dimension = 48.0;
  final MiuixVectorIcon symbol;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool highlight;
  final bool persistent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final solid = MediaQuery.highContrastOf(context);
    return Semantics(
      button: true,
      label: tooltip,
      enabled: onPressed != null,
      onTap: onPressed,
      excludeSemantics: true,
      child: HyperTooltip(
        message: tooltip,
        child: MiuixGlassIconButton(
          onPressed: onPressed,
          size: dimension,
          inheritTopBarMaterial: !persistent && !highlight,
          surfaceAlpha: highlight || solid ? 1 : .68,
          fill: highlight ? scheme.primary : AppEntityTokens.fillFor(context),
          shadow: null,
          child: MiuixIcon(
            vector: symbol,
            size: 24,
            tint: highlight ? scheme.onPrimary : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}
