import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import 'hyper_tooltip.dart';

enum HyperTone { primary, secondary, tertiary, text }

/// Marks the action area of a modal. Buttons in the content (copy, reveal,
/// retry) keep their regular appearance.
class HyperDialogActions extends InheritedWidget {
  const HyperDialogActions({super.key, required super.child});

  @override
  bool updateShouldNotify(HyperDialogActions oldWidget) => false;
}

class HyperAction extends StatelessWidget {
  const HyperAction({
    super.key,
    required this.onPressed,
    required this.child,
    this.semanticLabel,
    this.tone = HyperTone.primary,
    this.icon,
    this.onLongPress,
    this.foregroundColor,
    this.backgroundColor,
    this.textStyle,
    this.padding,
    this.minimumSize = const Size(48, 48),
    this.radius = 20,
    this.borderSide,
  });

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String? semanticLabel;
  final HyperTone tone;
  final Widget child;
  final Widget? icon;
  final Color? foregroundColor;
  final Color? backgroundColor;
  final TextStyle? textStyle;
  final EdgeInsetsGeometry? padding;
  final Size minimumSize;
  final double radius;
  final BorderSide? borderSide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dialog =
        context.dependOnInheritedWidgetOfExactType<HyperDialogActions>() !=
        null;
    final flat = tone == HyperTone.text && !dialog;
    final primary = tone == HyperTone.primary;
    final tertiary = tone == HyperTone.tertiary;
    final surface =
        backgroundColor ??
        (primary
            ? scheme.primary
            : flat
            ? Colors.transparent
            : tertiary
            ? scheme.tertiaryContainer
            : AppEntityTokens.subtleFillFor(context));
    final foreground =
        foregroundColor ??
        (primary
            ? (surface == scheme.error ? scheme.onError : scheme.onPrimary)
            : dialog
            ? scheme.onSurface
            : tertiary
            ? scheme.onTertiaryContainer
            : scheme.primary);
    final colors = MiuixButtonColors(
      color: surface,
      disabledColor: flat
          ? Colors.transparent
          : AppEntityTokens.subtleFillFor(context),
      contentColor: foreground,
      disabledContentColor: scheme.onSurfaceVariant.withValues(alpha: .64),
    );
    final actualColor = onPressed != null
        ? foreground
        : colors.disabledContentColor;
    final inset =
        padding ??
        EdgeInsets.symmetric(
          horizontal: flat ? 10 : 18,
          vertical: flat ? 8 : 11,
        );
    final label = IconTheme.merge(
      data: IconThemeData(color: actualColor, size: 20),
      child: DefaultTextStyle.merge(
        style: (textStyle ?? theme.textTheme.labelLarge!).copyWith(
          color: actualColor,
          fontWeight: FontWeight.w500,
          fontSize: textStyle?.fontSize ?? (flat ? 14 : 16),
        ),
        textAlign: TextAlign.center,
        child: icon == null
            ? child
            : Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  icon!,
                  const SizedBox(width: 7),
                  Flexible(child: child),
                ],
              ),
      ),
    );
    Widget body = dialog
        ? MiuixGlassDialogButton(
            onPressed: onPressed,
            enabled: onPressed != null,
            colors: colors,
            minHeight: 50,
            insideMargin: inset,
            cornerRadius: 18,
            child: Center(widthFactor: 1, heightFactor: 1, child: label),
          )
        : MiuixButton(
            onPressed: onPressed,
            enabled: onPressed != null,
            colors: colors,
            minWidth: minimumSize.width,
            minHeight: minimumSize.height,
            cornerRadius: radius,
            insideMargin: inset,
            child: Center(widthFactor: 1, heightFactor: 1, child: label),
          );
    if (borderSide != null && borderSide != BorderSide.none) {
      body = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: MiuixSquircleBorder(cornerRadius: radius, side: borderSide!),
        ),
        child: body,
      );
    }
    if (onPressed != null && onLongPress != null) {
      body = GestureDetector(onLongPress: onLongPress, child: body);
    }
    final name =
        semanticLabel ??
        switch (child) {
          Text(:final data, :final semanticsLabel) => semanticsLabel ?? data,
          _ => null,
        };
    if (name == null) return MergeSemantics(child: body);
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: name,
      excludeSemantics: true,
      onTap: onPressed,
      onLongPress: onPressed == null ? null : onLongPress,
      child: body,
    );
  }
}

enum HyperToolTone { plain, filled, tonal }

class HyperFieldTools extends InheritedWidget {
  const HyperFieldTools({super.key, required super.child});
  @override
  bool updateShouldNotify(HyperFieldTools oldWidget) => false;
}

class HyperBarTools extends InheritedWidget {
  const HyperBarTools({
    super.key,
    required this.ink,
    required this.fill,
    required super.child,
  });
  final Color ink;
  final Color fill;

  @override
  bool updateShouldNotify(HyperBarTools oldWidget) =>
      oldWidget.ink != ink || oldWidget.fill != fill;
}

class HyperIconAction extends StatelessWidget {
  const HyperIconAction({
    super.key,
    required this.onPressed,
    required this.icon,
    this.tooltip,
    this.onLongPress,
    this.iconSize,
    this.tone = HyperToolTone.plain,
    this.foregroundColor,
    this.backgroundColor,
    this.disabledBackgroundColor,
    this.size = 44,
    this.radius,
  });

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Widget icon;
  final String? tooltip;
  final HyperToolTone tone;
  final double? iconSize;
  final Color? foregroundColor;
  final Color? backgroundColor;
  final Color? disabledBackgroundColor;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final bar = context.dependOnInheritedWidgetOfExactType<HyperBarTools>();
    final inField =
        context.dependOnInheritedWidgetOfExactType<HyperFieldTools>() != null;
    final filled = tone == HyperToolTone.filled;
    final fill = !enabled && disabledBackgroundColor != null
        ? disabledBackgroundColor!
        : backgroundColor ??
              switch (tone) {
                HyperToolTone.plain => Colors.transparent,
                HyperToolTone.filled =>
                  enabled ? scheme.primary : scheme.surfaceContainerHighest,
                HyperToolTone.tonal => AppEntityTokens.subtleFillFor(context),
              };
    final color = !enabled
        ? scheme.onSurfaceVariant.withValues(alpha: .62)
        : foregroundColor ??
              (filled
                  ? scheme.onPrimary
                  : inField
                  ? scheme.onSurfaceVariant
                  : bar?.ink ?? scheme.onSurface);
    final side = size.clamp(48.0, double.infinity);
    final glyph = IconTheme.merge(
      data: IconThemeData(color: color, size: iconSize ?? 23),
      child: icon,
    );
    Widget result = bar != null && tone == HyperToolTone.plain
        ? MiuixGlassIconButton(
            onPressed: onPressed,
            size: side,
            fill: bar.fill,
            inheritTopBarMaterial: false,
            shadow: null,
            surfaceAlpha: MediaQuery.highContrastOf(context) ? 1 : .82,
            child: glyph,
          )
        : MiuixIconButton(
            onPressed: onPressed,
            enabled: enabled,
            minHeight: side,
            minWidth: side,
            cornerRadius: side / 2,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: fill,
                shape: MiuixSquircleBorder(cornerRadius: radius ?? size / 2),
              ),
              child: SizedBox.square(
                dimension: size,
                child: Center(child: glyph),
              ),
            ),
          );
    if (onPressed != null && onLongPress != null) {
      result = GestureDetector(onLongPress: onLongPress, child: result);
    }
    if (tooltip != null) {
      result = Semantics(
        container: true,
        button: true,
        enabled: enabled,
        label: tooltip,
        excludeSemantics: true,
        onTap: onPressed,
        onLongPress: enabled ? onLongPress : null,
        child: HyperTooltip(message: tooltip!, child: result),
      );
    }
    return result;
  }
}
