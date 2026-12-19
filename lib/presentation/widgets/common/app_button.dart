import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_progress.dart';

/// App Button - Unified button styles for the application
enum AppButtonType { primary, secondary, tertiary, outlined, text }

/// App Button widget
class AppButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final AppButtonType type;
  final Widget? icon;
  final Widget? trailing;
  final bool isFullWidth;
  final bool isLoading;
  final bool isDense;
  final double? width;
  final double? height;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final BorderSide? borderSide;
  final double borderRadius;
  final VoidCallback? onPressedWhileLoading;

  const AppButton({
    super.key,
    required this.text,
    this.onPressed,
    this.onLongPress,
    this.type = AppButtonType.primary,
    this.icon,
    this.trailing,
    this.isFullWidth = false,
    this.isLoading = false,
    this.isDense = false,
    this.width,
    this.height,
    this.backgroundColor,
    this.foregroundColor,
    this.borderSide,
    this.borderRadius = AppRadii.button,
    this.onPressedWhileLoading,
  });

  @override
  Widget build(BuildContext context) {
    final tone = switch (type) {
      AppButtonType.primary => HyperTone.primary,
      AppButtonType.secondary || AppButtonType.outlined => HyperTone.secondary,
      AppButtonType.tertiary => HyperTone.tertiary,
      AppButtonType.text => HyperTone.text,
    };
    return _applyWidth(
      HyperAction(
        semanticLabel: text,
        tone: tone,
        onPressed: isLoading ? onPressedWhileLoading : onPressed,
        onLongPress: onLongPress,
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        minimumSize: Size(48, height ?? (isDense ? 48 : 52)),
        padding: EdgeInsets.symmetric(
          horizontal: isDense ? 12 : 20,
          vertical: isDense ? 8 : 12,
        ),
        radius: borderRadius,
        borderSide: borderSide,
        child: _buildChild(context),
      ),
    );
  }

  Widget _applyWidth(Widget child) {
    if (isFullWidth || width != null) {
      return SizedBox(width: width ?? double.infinity, child: child);
    }

    return child;
  }

  Widget _buildChild(BuildContext context) {
    final loadingColor = foregroundColor ?? _foregroundForType(context);
    if (isLoading) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: isDense ? 16 : 20,
            height: isDense ? 16 : 20,
            child: HyperProgress(strokeWidth: 2, color: loadingColor),
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(text, textAlign: TextAlign.center)),
        ],
      );
    }

    if (icon != null || trailing != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[icon!, const SizedBox(width: 8)],
          Flexible(child: Text(text)),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      );
    }

    return Text(text);
  }

  Color _foregroundForType(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return switch (type) {
      AppButtonType.primary => colorScheme.onPrimary,
      AppButtonType.secondary ||
      AppButtonType.outlined ||
      AppButtonType.text => colorScheme.primary,
      AppButtonType.tertiary => colorScheme.onTertiaryContainer,
    };
  }
}

/// Icon button variant
class AppIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final bool isLoading;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double size;
  final double borderRadius;

  const AppIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.onLongPress,
    this.tooltip,
    this.isLoading = false,
    this.backgroundColor,
    this.foregroundColor,
    this.size = 44,
    this.borderRadius = AppRadii.button,
  });

  @override
  Widget build(BuildContext context) {
    return HyperIconAction(
      onPressed: isLoading ? null : onPressed,
      onLongPress: onLongPress,
      tooltip: tooltip,
      size: size,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      radius: borderRadius,
      icon: isLoading
          ? SizedBox.square(
              dimension: size * .5,
              child: HyperProgress(strokeWidth: 2, color: foregroundColor),
            )
          : HyperIcon(icon),
    );
  }
}
