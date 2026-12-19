import 'dart:ui' as ui;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

part 'soft_glass.dart';

enum GlassSurfacePreset { panel, floating, navigation, sheet, dialog }

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.padding,
    this.margin,
    this.fillColor,
    this.borderColor,
    this.blurSigma = AppGlassTokens.blurSigma,
    this.boxShadow,
    this.showHighlights = true,
    this.edgeIntensity = 1,
    this.preset = GlassSurfacePreset.panel,
  }) : assert(
         edgeIntensity >= 0 && edgeIntensity <= 1,
         'edgeIntensity must be between 0 and 1.',
       );

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? fillColor;
  final Color? borderColor;
  final double blurSigma;
  final List<BoxShadow>? boxShadow;
  final bool showHighlights;
  final double edgeIntensity;
  final GlassSurfacePreset preset;

  @override
  Widget build(BuildContext context) {
    final effectiveRadius =
        borderRadius ?? BorderRadius.circular(AppRadii.glassLarge);
    final requestedFill =
        fillColor ??
        switch (preset) {
          GlassSurfacePreset.panel => AppEntityTokens.fillFor(context),
          GlassSurfacePreset.floating => AppGlassTokens.panelFillFor(context),
          GlassSurfacePreset.navigation => AppGlassTokens.navigationFillFor(
            context,
          ),
          GlassSurfacePreset.sheet ||
          GlassSurfacePreset.dialog => AppGlassTokens.sheetFillFor(context),
        };
    // Keep legacy translucent panel colors opaque underneath scrolling text.
    final effectiveFill =
        preset == GlassSurfacePreset.panel && requestedFill.a < 1
        ? Color.alphaBlend(requestedFill, AppEntityTokens.fillFor(context))
        : requestedFill;
    final content = Padding(padding: padding ?? EdgeInsets.zero, child: child);

    final floating = preset != GlassSurfacePreset.panel;
    final surface = _GlassMaterial(
      edge: showHighlights ? edgeIntensity : 0,
      borderRadius: effectiveRadius,
      fillColor: effectiveFill,
      borderColor: borderColor,
      blurSigma: blurSigma,
      preset: preset,
      child: content,
    );

    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: floating
          ? DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: effectiveRadius,
                boxShadow:
                    boxShadow ??
                    (preset == GlassSurfacePreset.navigation
                        ? AppShadows.navigation
                        : AppShadows.glass),
              ),
              child: surface,
            )
          : surface,
    );
  }
}

class _GlassMaterial extends StatelessWidget {
  const _GlassMaterial({
    required this.edge,
    required this.borderRadius,
    required this.fillColor,
    required this.child,
    this.borderColor,
    this.blurSigma = AppGlassTokens.blurSigma,
    this.preset = GlassSurfacePreset.panel,
  });

  final double edge;
  final BorderRadius borderRadius;
  final Color fillColor;
  final Color? borderColor;
  final double blurSigma;
  final GlassSurfacePreset preset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isFloating = preset != GlassSurfacePreset.panel;
    final rim =
        borderColor ??
        (isDark ? AppGlassTokens.darkBorder : AppGlassTokens.lightBorder);
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final effectiveBlurSigma = blurSigma.clamp(0.0, 12.0).toDouble();
    if (preset == GlassSurfacePreset.navigation && !highContrast) {
      return _SoftGlass(
        radius: borderRadius,
        fill: fillColor,
        sigma: effectiveBlurSigma,
        edge: edge,
        child: child,
      );
    }
    if (!isFloating || highContrast) {
      final shape = MiuixGlassShape(borderRadius: borderRadius);
      return ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: MiuixSurface(
          color: highContrast && isFloating
              ? AppEntityTokens.fillFor(context)
              : fillColor,
          cornerRadius: borderRadius.topLeft.x,
          border: borderColor != null || highContrast && isFloating
              ? Border.all(color: rim, width: .8)
              : null,
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
    }
    final shape = MiuixGlassShape(
      borderRadius: borderRadius,
      smoothing: preset == GlassSurfacePreset.floating ? .55 : 1,
    );
    final large =
        preset == GlassSurfacePreset.dialog ||
        preset == GlassSurfacePreset.sheet;
    final panel = MiuixGlassPanel(
      shape: shape,
      fill: fillColor,
      shading: false,
      shadow: null,
      stroke: edge <= 0
          ? null
          : large
          ? MiuixGlassStrokes.big(isDark)
          : MiuixGlassStrokes.small(isDark),
      child: Material(type: MaterialType.transparency, child: child),
    );
    // Clip the live blur to exactly the same path that draws the glass edge.
    // Sampling the whole screen each frame isn't needed for a local overlay.
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: effectiveBlurSigma <= 0
          ? panel
          : BackdropFilter.grouped(
              filter: ui.ImageFilter.blur(
                sigmaX: effectiveBlurSigma,
                sigmaY: effectiveBlurSigma,
              ),
              child: panel,
            ),
    );
  }
}
