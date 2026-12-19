import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Rendering cost and semantic role of a surface.
///
/// Kept for compatibility with design-system widgets; the original screens do
/// not need to know which concrete paint treatment a surface uses.
enum AppSurfaceStyle { ledger, raised, glass, danger }

/// Shared surface colors and semantic accents.
class AppPalette {
  const AppPalette._();

  static const pageBackground = Color(0xFFF5F5F7);
  static const raisedWhite = Color(0xFFFFFFFF);
  static const mistLayer = Color(0xFFECECEF);
  static const ink = Color(0xFF171719);
  static const mutedInk = Color(0xFF63636B);
  static const accentBlue = Color(0xFF0861DF);
  static const accentOutline = Color(0xFFA4C7FF);
  static const accentSurface = Color(0xFFE8F1FF);
  static const skyAccent = Color(0xFF75B7FC);
  static const skySoft = Color(0xFFEEF4FF);
  static const coralAccent = Color(0xFFB63837);
  static const coralSoft = Color(0xFFFFECEA);
  static const sunAccent = Color(0xFFF4C76C);

  // Semantic colors for existing screens.
  static const coldBackground = pageBackground;
  static const mistBlue = mistLayer;
  static const primaryMuted = accentOutline;
  static const amountMuted = ink;
  static const actionPrimary = accentBlue;
  static const actionSecondary = Color(0xFF3F598A);
  static const actionTertiary = Color(0xFF4364B6);
  static const actionOutline = accentOutline;
  static const actionContainer = accentSurface;
  static const actionSoftFill = Color(0xFFEFF4FE);
  static const textPrimary = ink;
  static const textSecondary = mutedInk;
  static const outlineMuted = Color(0xFFE9E9EC);
  static const cardFill = raisedWhite;
  static const elevatedFill = mistLayer;
  static const selectedFill = actionContainer;
  static const successMuted = Color(0xFF167253);
  static const warningMuted = Color(0xFF895D16);
  static const errorMuted = coralAccent;
  // Compatibility shadow/highlight names stay available, but flat surfaces do
  // not paint them.
  static const shadowMuted = Colors.transparent;
  static const shadowDeep = Colors.transparent;
  static const frostHighlight = Colors.transparent;
  static const frostLine = Color(0x66D6D6DB);
  static const darkSurface = Color(0xFF070708);

  // Compatibility aliases retained for widgets created during the previous
  // visual-system work. They intentionally point at the fresh palette.
  static const receiptWhite = coldBackground;
  static const copyPaper = mistBlue;
  static const inkBlack = textPrimary;
  static const graphite = textSecondary;
  static const financeTeal = actionPrimary;
  static const sealRed = errorMuted;

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color textPrimaryFor(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface;

  static Color textSecondaryFor(BuildContext context) =>
      Theme.of(context).colorScheme.onSurfaceVariant;

  static Color amountFor(BuildContext context) =>
      isDark(context) ? Theme.of(context).colorScheme.onSurface : amountMuted;

  static Color actionPrimaryFor(BuildContext context) =>
      isDark(context) ? Theme.of(context).colorScheme.primary : actionPrimary;

  static Color actionSecondaryFor(BuildContext context) => isDark(context)
      ? Theme.of(context).colorScheme.secondary
      : actionSecondary;

  static Color actionOutlineFor(BuildContext context, {double alpha = 1}) =>
      (isDark(context) ? Theme.of(context).colorScheme.primary : actionOutline)
          .withValues(alpha: alpha);

  static Color actionContainerFor(BuildContext context, {double alpha = 1}) =>
      (isDark(context)
              ? Theme.of(context).colorScheme.primaryContainer
              : actionContainer)
          .withValues(alpha: alpha);

  static Color actionSoftFillFor(BuildContext context, {double alpha = 1}) =>
      (isDark(context)
              ? Theme.of(context).colorScheme.secondaryContainer
              : actionSoftFill)
          .withValues(alpha: alpha);

  static Color selectedFillFor(BuildContext context) => isDark(context)
      ? Theme.of(context).colorScheme.primaryContainer
      : selectedFill;

  static Color cardFillFor(BuildContext context) => isDark(context)
      ? Theme.of(context).colorScheme.surfaceContainerLow
      : cardFill;

  static Color elevatedFillFor(BuildContext context, {double alpha = 1}) =>
      (isDark(context)
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : elevatedFill)
          .withValues(alpha: alpha);
}

/// MiSans for headings and amounts, Noto Sans SC for reading.
class AppTypography {
  const AppTypography._();

  /// Support small labels at normal scale without enlarging headings.
  ///
  /// This is composed with the platform [TextScaler] rather than baked into
  /// individual styles so explicit widget font sizes and Material defaults
  /// move together while accessibility scaling remains intact.
  static const uiFontSizeStep = 1.0;

  static const displayFamily = 'MiSans';
  static const bodyFamily = 'NotoSansSC';
  static const labelFamily = bodyFamily;
  static const numberFamily = displayFamily;
  static const utilityFamily = bodyFamily;
  static const fontFallback = <String>[bodyFamily];

  static const tabularFigures = <FontFeature>[FontFeature.tabularFigures()];

  static TextScaler enlargeUiText(TextScaler platformScaler) =>
      platformScaler is _UiTextStepScaler
      ? platformScaler
      : _UiTextStepScaler(platformScaler);

  /// Applies the app-wide font-size step while retaining the untouched
  /// platform scaler in a separate scope. Material widgets may clamp their
  /// descendant [MediaQuery] (for example AppBar titles), so the separate
  /// scope is required for reliable local opt-out.
  static Widget applyUiTextSize({
    required BuildContext context,
    required Widget child,
  }) {
    final mediaQuery = MediaQuery.of(context);
    final currentScaler = mediaQuery.textScaler;
    final platformScaler = currentScaler is _UiTextStepScaler
        ? currentScaler.platformScaler
        : currentScaler;

    return _PlatformTextScalerScope(
      scaler: platformScaler,
      child: MediaQuery(
        data: mediaQuery.copyWith(textScaler: enlargeUiText(platformScaler)),
        child: child,
      ),
    );
  }

  /// Removes the app's fixed size step for copy that must keep its original
  /// size, currently the main page titles in the upper-left corner.
  /// Existing Material upper bounds (such as AppBar's title scale cap) remain
  /// effective, so accessibility behavior is unchanged as well.
  static Widget preserveOriginalSize({required Widget child}) =>
      _PreserveOriginalTextSize(child: child);

  /// Returns only the user's accessibility scale, excluding the app's fixed
  /// one-pixel typography step. Layout breakpoints must use this value so the
  /// normal UI size does not accidentally activate large-text layouts.
  static double accessibilityScaleOf(BuildContext context) {
    final scopedPlatformScaler = _PlatformTextScalerScope.maybeOf(context);
    if (scopedPlatformScaler != null) {
      return scopedPlatformScaler.scale(14) / 14;
    }
    final scaler = MediaQuery.textScalerOf(context);
    final platformScaler = scaler is _UiTextStepScaler
        ? scaler.platformScaler
        : scaler;
    return platformScaler.scale(14) / 14;
  }

  static TextTheme textTheme(Brightness brightness) {
    final primary = brightness == Brightness.dark
        ? const Color(0xFFF5F5F7)
        : AppPalette.textPrimary;
    final secondary = brightness == Brightness.dark
        ? const Color(0xFFB3B3BB)
        : AppPalette.textSecondary;

    return TextTheme(
      displayLarge: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 44,
        height: 1.12,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.8,
        color: primary,
      ),
      displayMedium: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 38,
        height: 1.15,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.68,
        color: primary,
      ),
      displaySmall: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 32,
        height: 1.18,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.56,
        color: primary,
      ),
      headlineLarge: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 34,
        height: 1.2,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.45,
        color: primary,
      ),
      headlineMedium: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 32,
        height: 1.22,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.3,
        color: primary,
      ),
      headlineSmall: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 22,
        height: 1.25,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.18,
        color: primary,
      ),
      titleLarge: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 20,
        height: 1.3,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.1,
        color: primary,
      ),
      titleMedium: TextStyle(
        fontFamily: displayFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 17,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: primary,
      ),
      titleSmall: TextStyle(
        fontFamily: labelFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 14,
        height: 1.35,
        fontWeight: FontWeight.w500,
        color: primary,
      ),
      bodyLarge: TextStyle(
        fontFamily: bodyFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 16,
        height: 1.55,
        fontWeight: FontWeight.w400,
        color: primary,
      ),
      bodyMedium: TextStyle(
        fontFamily: bodyFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 14,
        height: 1.5,
        fontWeight: FontWeight.w400,
        color: primary,
      ),
      bodySmall: TextStyle(
        fontFamily: bodyFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 12,
        height: 1.45,
        fontWeight: FontWeight.w400,
        color: secondary,
      ),
      labelLarge: TextStyle(
        fontFamily: labelFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 14,
        height: 1.25,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.1,
        color: primary,
      ),
      labelMedium: TextStyle(
        fontFamily: labelFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 12,
        height: 1.25,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.2,
        color: secondary,
      ),
      labelSmall: TextStyle(
        fontFamily: labelFamily,
        fontFamilyFallback: fontFallback,
        fontSize: 10,
        height: 1.25,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.3,
        color: secondary,
      ),
    );
  }

  static TextStyle amount(
    BuildContext context, {
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: numberFamily,
      fontFamilyFallback: fontFallback,
      fontSize: fontSize,
      height: 1.1,
      fontWeight: fontWeight,
      fontFeatures: tabularFigures,
      color: color ?? AppPalette.amountFor(context),
    );
  }

  static TextStyle utility(
    BuildContext context, {
    double fontSize = 11,
    Color? color,
  }) => TextStyle(
    fontFamily: utilityFamily,
    fontFamilyFallback: fontFallback,
    fontSize: fontSize,
    height: 1.25,
    fontFeatures: tabularFigures,
    letterSpacing: 0.24,
    color: color ?? AppPalette.textSecondaryFor(context),
  );
}

// MediaQueryData 比较新旧设置时需要稳定的比例。系统 scale() 会读取
// 最新值，在 getter 中调用会使新旧比例一起变化，漏掉运行中的字号更新。
// 仅缓存比较值，排版仍逐个字号使用系统的非线性缩放。
final class _UiTextStepScaler extends TextScaler {
  _UiTextStepScaler(this.platformScaler)
    : textScaleFactor = platformScaler.scale(14) / 14;

  final TextScaler platformScaler;

  @override
  double scale(double fontSize) => platformScaler.scale(
    fontSize +
        AppTypography.uiFontSizeStep * ((18 - fontSize) / 4).clamp(0.0, 1.0),
  );

  @override
  final double textScaleFactor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _UiTextStepScaler && other.platformScaler == platformScaler;

  @override
  int get hashCode => platformScaler.hashCode;

  @override
  String toString() => '$platformScaler with small-text adjustment';
}

/// Uses the original platform size while retaining any maximum scale already
/// imposed by an ancestor Material widget. The app-wide additive scaler is
/// always larger than the platform result, so choosing the smaller effective
/// size removes only that step or honors the ancestor cap.
final class _OriginalSizeTextScaler extends TextScaler {
  _OriginalSizeTextScaler({
    required this.platformScaler,
    required this.effectiveScaler,
  }) : textScaleFactor =
           math.min(platformScaler.scale(14), effectiveScaler.scale(14)) / 14;

  final TextScaler platformScaler;
  final TextScaler effectiveScaler;

  @override
  double scale(double fontSize) {
    final originalSize = platformScaler.scale(fontSize);
    final effectiveSize = effectiveScaler.scale(fontSize);
    return originalSize <= effectiveSize ? originalSize : effectiveSize;
  }

  @override
  final double textScaleFactor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _OriginalSizeTextScaler &&
          other.platformScaler == platformScaler &&
          other.effectiveScaler == effectiveScaler;

  @override
  int get hashCode => Object.hash(platformScaler, effectiveScaler);
}

/// Resolves its scaler only after it has been mounted at the final text
/// location. AppBar adds its 1.34x MediaQuery cap around the title widget after
/// the page builds; resolving eagerly would insert an inner MediaQuery that
/// accidentally overrides that cap.
class _PreserveOriginalTextSize extends StatelessWidget {
  const _PreserveOriginalTextSize({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final effectiveScaler = mediaQuery.textScaler;
    final scopedPlatformScaler = _PlatformTextScalerScope.maybeOf(context);
    final platformScaler =
        scopedPlatformScaler ??
        (effectiveScaler is _UiTextStepScaler
            ? effectiveScaler.platformScaler
            : null);
    if (platformScaler == null) return child;

    return MediaQuery(
      data: mediaQuery.copyWith(
        textScaler: _OriginalSizeTextScaler(
          platformScaler: platformScaler,
          effectiveScaler: effectiveScaler,
        ),
      ),
      child: child,
    );
  }
}

class _PlatformTextScalerScope extends InheritedWidget {
  const _PlatformTextScalerScope({required this.scaler, required super.child});

  final TextScaler scaler;

  static TextScaler? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_PlatformTextScalerScope>()
      ?.scaler;

  @override
  bool updateShouldNotify(_PlatformTextScalerScope oldWidget) =>
      scaler != oldWidget.scaler;
}

class AppSpacing {
  const AppSpacing._();

  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const page = 16.0;
  static const minTouchTarget = 48.0;
}

class AppMotion {
  const AppMotion._();

  static const fast = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 190);
  static const emphasized = Duration(milliseconds: 260);
  static const curve = Cubic(0.20, 0.82, 0.20, 1);

  static bool reduceMotion(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  static Duration adaptive(BuildContext context, Duration duration) =>
      reduceMotion(context) ? Duration.zero : duration;
}

class AppRadii {
  const AppRadii._();

  static const small = 10.0;
  static const control = 14.0;
  static const card = 24.0;
  static const large = 26.0;

  // Shared overlay shapes.
  static const chip = 999.0;
  static const glassLarge = 24.0;
  static const nav = 38.0;
  static const button = 28.0;
  static const sheet = 32.0;
}

/// Opaque content surfaces. These tokens never require a backdrop filter.
class AppEntityTokens {
  const AppEntityTokens._();

  static const lightFill = AppPalette.raisedWhite;
  static const lightSubtleFill = AppPalette.mistLayer;
  static const lightBorder = Color(0xFFE9E9EC);
  static const lightStrongBorder = Color(0xFFD6D6DB);
  static const lightRidge = Colors.transparent;
  static const lightHighlight = Colors.transparent;

  static const darkFill = Color(0xFF1C1C1E);
  static const darkSubtleFill = Color(0xFF2B2B2E);
  static const darkBorder = Color(0xFF303033);
  static const darkStrongBorder = Color(0xFF444449);
  static const darkRidge = Colors.transparent;
  static const darkHighlight = Colors.transparent;

  static const lightShadow = <BoxShadow>[];
  static const darkShadow = <BoxShadow>[];
  static const lightControlShadow = <BoxShadow>[];
  static const darkControlShadow = <BoxShadow>[];

  static Color fillFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkFill : lightFill;

  static Color subtleFillFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkSubtleFill : lightSubtleFill;

  static Color borderFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkBorder : lightBorder;

  static Color strongBorderFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkStrongBorder : lightStrongBorder;

  static Color ridgeFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkRidge : lightRidge;

  static Color highlightFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkHighlight : lightHighlight;

  static List<BoxShadow> shadowFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkShadow : lightShadow;

  static List<BoxShadow> controlShadowFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkControlShadow : lightControlShadow;
}

/// Compatibility shape for widgets that still use the former relief API.
///
/// It now paints only [RoundedRectangleBorder]'s uniform outline. The former
/// highlight and ridge values remain as inert fields so feature widgets can be
/// migrated independently without changing their public API.
class AppReliefRoundedRectangleBorder extends RoundedRectangleBorder {
  const AppReliefRoundedRectangleBorder({
    required Color highlightColor,
    required Color ridgeColor,
    double ridgeWidth = 0,
    super.side,
    super.borderRadius,
  }) : highlightColor = Colors.transparent,
       ridgeColor = Colors.transparent,
       ridgeWidth = 0;

  final Color highlightColor;
  final Color ridgeColor;
  final double ridgeWidth;

  @override
  AppReliefRoundedRectangleBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) => AppReliefRoundedRectangleBorder(
    highlightColor: highlightColor,
    ridgeColor: ridgeColor,
    ridgeWidth: ridgeWidth,
    side: side ?? this.side,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  @override
  AppReliefRoundedRectangleBorder scale(double t) =>
      AppReliefRoundedRectangleBorder(
        highlightColor: highlightColor.withValues(alpha: highlightColor.a * t),
        ridgeColor: ridgeColor.withValues(alpha: ridgeColor.a * t),
        ridgeWidth: ridgeWidth * t,
        side: side.scale(t),
        borderRadius: borderRadius * t,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is RoundedRectangleBorder) {
      final fromHighlight = a is AppReliefRoundedRectangleBorder
          ? a.highlightColor
          : Colors.transparent;
      final fromRidge = a is AppReliefRoundedRectangleBorder
          ? a.ridgeColor
          : Colors.transparent;
      final fromRidgeWidth = a is AppReliefRoundedRectangleBorder
          ? a.ridgeWidth
          : 0.0;
      return AppReliefRoundedRectangleBorder(
        highlightColor: Color.lerp(fromHighlight, highlightColor, t)!,
        ridgeColor: Color.lerp(fromRidge, ridgeColor, t)!,
        ridgeWidth: fromRidgeWidth + (ridgeWidth - fromRidgeWidth) * t,
        side: BorderSide.lerp(a.side, side, t),
        borderRadius: BorderRadiusGeometry.lerp(
          a.borderRadius,
          borderRadius,
          t,
        )!,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is RoundedRectangleBorder) {
      final toHighlight = b is AppReliefRoundedRectangleBorder
          ? b.highlightColor
          : Colors.transparent;
      final toRidge = b is AppReliefRoundedRectangleBorder
          ? b.ridgeColor
          : Colors.transparent;
      final toRidgeWidth = b is AppReliefRoundedRectangleBorder
          ? b.ridgeWidth
          : 0.0;
      return AppReliefRoundedRectangleBorder(
        highlightColor: Color.lerp(highlightColor, toHighlight, t)!,
        ridgeColor: Color.lerp(ridgeColor, toRidge, t)!,
        ridgeWidth: ridgeWidth + (toRidgeWidth - ridgeWidth) * t,
        side: BorderSide.lerp(side, b.side, t),
        borderRadius: BorderRadiusGeometry.lerp(
          borderRadius,
          b.borderRadius,
          t,
        )!,
      );
    }
    return super.lerpTo(b, t);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppReliefRoundedRectangleBorder &&
          other.side == side &&
          other.borderRadius == borderRadius &&
          other.highlightColor == highlightColor &&
          other.ridgeColor == ridgeColor &&
          other.ridgeWidth == ridgeWidth;

  @override
  int get hashCode =>
      Object.hash(side, borderRadius, highlightColor, ridgeColor, ridgeWidth);
}

/// Compatibility input outline for widgets that still use the former relief
/// API. It now paints only [OutlineInputBorder]'s uniform outline.
class AppReliefInputBorder extends OutlineInputBorder {
  const AppReliefInputBorder({
    required Color highlightColor,
    required Color ridgeColor,
    double ridgeWidth = 0,
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
  }) : highlightColor = Colors.transparent,
       ridgeColor = Colors.transparent,
       ridgeWidth = 0;

  final Color highlightColor;
  final Color ridgeColor;
  final double ridgeWidth;

  @override
  AppReliefInputBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => AppReliefInputBorder(
    highlightColor: highlightColor,
    ridgeColor: ridgeColor,
    ridgeWidth: ridgeWidth,
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
    gapPadding: gapPadding ?? this.gapPadding,
  );

  @override
  AppReliefInputBorder scale(double t) => AppReliefInputBorder(
    highlightColor: highlightColor.withValues(alpha: highlightColor.a * t),
    ridgeColor: ridgeColor.withValues(alpha: ridgeColor.a * t),
    ridgeWidth: ridgeWidth * t,
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
    gapPadding: gapPadding * t,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is OutlineInputBorder) {
      final fromHighlight = a is AppReliefInputBorder
          ? a.highlightColor
          : Colors.transparent;
      final fromRidge = a is AppReliefInputBorder
          ? a.ridgeColor
          : Colors.transparent;
      final fromRidgeWidth = a is AppReliefInputBorder ? a.ridgeWidth : 0.0;
      return AppReliefInputBorder(
        highlightColor: Color.lerp(fromHighlight, highlightColor, t)!,
        ridgeColor: Color.lerp(fromRidge, ridgeColor, t)!,
        ridgeWidth: fromRidgeWidth + (ridgeWidth - fromRidgeWidth) * t,
        borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
        borderRadius: BorderRadius.lerp(a.borderRadius, borderRadius, t)!,
        gapPadding: a.gapPadding + (gapPadding - a.gapPadding) * t,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is OutlineInputBorder) {
      final toHighlight = b is AppReliefInputBorder
          ? b.highlightColor
          : Colors.transparent;
      final toRidge = b is AppReliefInputBorder
          ? b.ridgeColor
          : Colors.transparent;
      final toRidgeWidth = b is AppReliefInputBorder ? b.ridgeWidth : 0.0;
      return AppReliefInputBorder(
        highlightColor: Color.lerp(highlightColor, toHighlight, t)!,
        ridgeColor: Color.lerp(ridgeColor, toRidge, t)!,
        ridgeWidth: ridgeWidth + (toRidgeWidth - ridgeWidth) * t,
        borderSide: BorderSide.lerp(borderSide, b.borderSide, t),
        borderRadius: BorderRadius.lerp(borderRadius, b.borderRadius, t)!,
        gapPadding: gapPadding + (b.gapPadding - gapPadding) * t,
      );
    }
    return super.lerpTo(b, t);
  }

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) {
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppReliefInputBorder &&
          other.borderSide == borderSide &&
          other.borderRadius == borderRadius &&
          other.gapPadding == gapPadding &&
          other.highlightColor == highlightColor &&
          other.ridgeColor == ridgeColor &&
          other.ridgeWidth == ridgeWidth;

  @override
  int get hashCode => Object.hash(
    borderSide,
    borderRadius,
    gapPadding,
    highlightColor,
    ridgeColor,
    ridgeWidth,
  );
}

class AppGlassTokens {
  const AppGlassTokens._();

  static const blurSigma = 12.0;
  // A translucent control layer, with more opacity for reading dialogs.
  static const lightFill = Color(0xCFFFFFFF);
  static const darkFill = Color(0xDB202023);
  static const lightModalFill = Color(0xF0FFFFFF);
  static const darkModalFill = Color(0xF0212124);
  static const lightBorder = Color(0xCEFFFFFF);
  static const darkBorder = Color(0x29FFFFFF);
  static const sheetFill = lightModalFill;
  static const contentFill = AppEntityTokens.lightFill;
  static const refractionTint = Color(0x14A4C7FF);
  static const innerHairline = Colors.transparent;
  // At the bottom of the feed, keep more of the moving backdrop visible.
  static const lightNavigation = Color(0x66FFFFFF);
  static const darkNavigation = Color(0x80232429);
  static const navigationBlur = 7.0;
  static const navHeight = 62.0;

  static Color navigationFillFor(BuildContext context) =>
      MediaQuery.highContrastOf(context)
      ? AppEntityTokens.fillFor(context)
      : AppPalette.isDark(context)
      ? darkNavigation
      : lightNavigation;

  static Color panelFillFor(BuildContext context) =>
      MediaQuery.maybeOf(context)?.highContrast == true
      ? AppEntityTokens.fillFor(context)
      : AppPalette.isDark(context)
      ? darkFill
      : lightFill;

  static Color contentFillFor(BuildContext context) =>
      AppEntityTokens.fillFor(context);

  static Color sheetFillFor(BuildContext context) =>
      AppPalette.isDark(context) ? darkModalFill : lightModalFill;
}

class AppShadows {
  const AppShadows._();

  static const card = AppEntityTokens.lightShadow;
  // Outer blur already clips the lens. A translated cutout produces a second rim.
  static const navigation = <BoxShadow>[
    BoxShadow(
      color: Color(0x28132745),
      blurRadius: 18,
      blurStyle: BlurStyle.outer,
    ),
    BoxShadow(
      color: Color(0x15122140),
      blurRadius: 3,
      blurStyle: BlurStyle.outer,
    ),
  ];
  static const glass = <BoxShadow>[
    BoxShadow(color: Color(0x120F1426), blurRadius: 24, offset: Offset(0, 5)),
    BoxShadow(color: Color(0x080F1426), blurRadius: 5, offset: Offset(0, 1)),
  ];
}
