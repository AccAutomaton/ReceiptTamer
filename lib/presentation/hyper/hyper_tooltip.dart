import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

/// RawTooltip owns the touch, hover and accessibility triggers. The visible
/// overlay is a Miuix plain tooltip without a caret, positioned by Flutter.
class HyperTooltip extends StatelessWidget {
  const HyperTooltip({
    super.key,
    required this.message,
    required this.child,
    this.triggerMode = TooltipTriggerMode.longPress,
    this.positionDelegate,
  });

  final String message;
  final Widget child;
  final TooltipTriggerMode triggerMode;
  final TooltipPositionDelegate? positionDelegate;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return child;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return RawTooltip(
      semanticsTooltip: message,
      triggerMode: triggerMode,
      positionDelegate: positionDelegate,
      touchDelay: MiuixTooltipDefaults.tooltipDuration,
      ignorePointer: true,
      animationStyle: reduced
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: MiuixTooltipDefaults.animationDuration,
              curve: Curves.easeOutCubic,
            ),
      tooltipBuilder: (context, animation) => FadeTransition(
        opacity: animation,
        child: MiuixPlainTooltip(
          scope: const MiuixTooltipScope(
            positioning: MiuixTooltipAnchorPosition.below,
            anchorBounds: Rect.zero,
          ),
          maxWidth: MediaQuery.sizeOf(context).width.clamp(120, 352) - 40,
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
      child: child,
    );
  }
}
