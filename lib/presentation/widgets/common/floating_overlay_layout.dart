import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

typedef FloatingOverlayBodyBuilder =
    Widget Function(BuildContext context, EdgeInsets contentPadding);

class FloatingOverlayLayout extends StatefulWidget {
  const FloatingOverlayLayout({
    super.key,
    required this.bodyBuilder,
    this.top,
    this.bottom,
    this.topMargin = const EdgeInsets.fromLTRB(12, 8, 12, 0),
    this.bottomMargin = const EdgeInsets.fromLTRB(12, 0, 12, 12),
    this.overlayPadding = const EdgeInsets.all(12),
    this.topSpacing = 8,
    this.bottomSpacing = 8,
    this.navigationGap = 0,
    this.fadeTop = true,
    this.wrapTopInSurface = true,
    this.wrapBottomInSurface = true,
  });

  final FloatingOverlayBodyBuilder bodyBuilder;
  final Widget? top;
  final Widget? bottom;
  final EdgeInsetsGeometry topMargin;
  final EdgeInsetsGeometry bottomMargin;
  final EdgeInsetsGeometry overlayPadding;
  final double topSpacing;
  final double bottomSpacing;

  /// A second floating surface (the main navigation) sits below this one.
  /// Soften only the sliver of text between the two, before drawing either.
  final double navigationGap;
  final bool fadeTop;
  final bool wrapTopInSurface;
  final bool wrapBottomInSurface;

  @override
  State<FloatingOverlayLayout> createState() => _FloatingOverlayLayoutState();
}

class _FloatingOverlayLayoutState extends State<FloatingOverlayLayout> {
  double _topHeight = 0;
  double _bottomHeight = 0;

  void _setTopSize(Size size) {
    if ((size.height - _topHeight).abs() < 0.5) return;
    setState(() => _topHeight = size.height);
  }

  void _setBottomSize(Size size) {
    if ((size.height - _bottomHeight).abs() < 0.5) return;
    setState(() => _bottomHeight = size.height);
  }

  @override
  Widget build(BuildContext context) {
    final contentPadding = EdgeInsets.only(
      top: widget.top == null ? 0 : _topHeight + widget.topSpacing,
      bottom: widget.bottom == null ? 0 : _bottomHeight + widget.bottomSpacing,
    );

    final bottomMargin = _bottomMarginFor(context);
    return Stack(
      children: [
        Positioned.fill(
          child: ScrollEdgeFog(
            showTop: widget.fadeTop,
            fadeTopToTransparent: widget.top == null,
            topInset: contentPadding.top,
            // Do not hide the moving feed behind a solid bottom guard.
            // The body uses contentPadding.bottom on its final scroll item.
            showBottom: false,
            child: widget.bodyBuilder(context, contentPadding),
          ),
        ),
        if (widget.top != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _MeasureSize(
              onChange: _setTopSize,
              child: _buildOverlay(
                context: context,
                margin: widget.topMargin,
                child: widget.top!,
                wrapInSurface: widget.wrapTopInSurface,
              ),
            ),
          ),
        if (widget.bottom != null &&
            widget.navigationGap == 0 &&
            MediaQuery.viewInsetsOf(context).bottom == 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: bottomMargin.bottom + 6,
            child: const GestureAreaFade(),
          ),
        if (widget.bottom != null && widget.navigationGap > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomMargin.bottom - widget.navigationGap - 16,
            height: 32 + widget.navigationGap,
            child: const IgnorePointer(child: _NavigationGap()),
          ),
        if (widget.bottom != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _MeasureSize(
              onChange: _setBottomSize,
              child: _buildOverlay(
                context: context,
                margin: bottomMargin,
                child: widget.bottom!,
                wrapInSurface: widget.wrapBottomInSurface,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOverlay({
    required BuildContext context,
    required EdgeInsetsGeometry margin,
    required Widget child,
    required bool wrapInSurface,
  }) {
    if (wrapInSurface) {
      return _buildOverlaySurface(
        context: context,
        margin: margin,
        child: child,
      );
    }

    return RepaintBoundary(
      child: Padding(padding: margin, child: child),
    );
  }

  Widget _buildOverlaySurface({
    required BuildContext context,
    required EdgeInsetsGeometry margin,
    required Widget child,
  }) {
    return RepaintBoundary(
      child: GlassSurface(
        margin: margin,
        padding: widget.overlayPadding,
        fillColor: AppGlassTokens.panelFillFor(context),
        blurSigma: 10,
        preset: GlassSurfacePreset.floating,
        borderRadius: BorderRadius.circular(AppRadii.card),
        edgeIntensity: 0.44,
        child: child,
      ),
    );
  }

  EdgeInsets _bottomMarginFor(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final margin = widget.bottomMargin.resolve(textDirection);
    return margin.copyWith(bottom: margin.bottom + bottomInset);
  }
}

class _NavigationGap extends StatelessWidget {
  const _NavigationGap();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = Color.lerp(
      colors.surface,
      colors.surfaceContainerHighest,
      0.19,
    )!;
    final clear = tint.withValues(alpha: 0);
    final soft = tint.withValues(alpha: 0.62);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [clear, soft, soft, clear],
          stops: const [0, 0.36, 0.64, 1],
        ),
      ),
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderMeasureSize(onChange);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderMeasureSize renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _oldSize;

  @override
  void performLayout() {
    super.performLayout();

    final newSize = child?.size ?? Size.zero;
    if (_oldSize == newSize) return;
    _oldSize = newSize;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) {
        onChange(newSize);
      }
    });
  }
}
