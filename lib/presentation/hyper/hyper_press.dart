import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

/// Folme feedback on application-specific interactive surfaces. Avoid scaling
/// scrollable rows. Their natural press tint also works with reduced motion.
class HyperPress extends StatelessWidget {
  const HyperPress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.scale = 1,
    this.autofocus = false,
    this.mergeSemantics = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final double scale;
  final bool autofocus;

  /// Set to false if the child contains a distinct action.
  final bool mergeSemantics;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) {
      if (onLongPress == null) return child;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: child,
      );
    }
    final pressedScale = !MediaQuery.disableAnimationsOf(context) && scale < 1;
    final pressable = MiuixPressable(
      onPressed: onTap,
      onLongPress: onLongPress,
      borderRadius: borderRadius,
      feedbackType: pressedScale
          ? MiuixPressFeedbackType.sink
          : MiuixPressFeedbackType.none,
      sinkAmount: scale,
      autofocus: autofocus,
      child: child,
    );
    return mergeSemantics ? MergeSemantics(child: pressable) : pressable;
  }
}
