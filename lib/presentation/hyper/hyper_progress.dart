import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

/// Both modes announce a determinate value when a job reports progress.
/// Pause orbital movement when the system requests reduced animation.
class HyperProgress extends StatelessWidget {
  const HyperProgress({
    super.key,
    this.value,
    this.color,
    this.backgroundColor,
    this.strokeWidth = 2.5,
    this.semanticsLabel,
  }) : linear = false;
  const HyperProgress.line({
    super.key,
    this.value,
    this.semanticsLabel,
    this.color,
    this.backgroundColor,
    this.strokeWidth = 6,
  }) : linear = true;

  final bool linear;
  final double? value;
  final Color? color;
  final Color? backgroundColor;
  final double strokeWidth;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = MiuixProgressIndicatorColors(
      foregroundColor: color ?? scheme.primary,
      disabledForegroundColor: scheme.onSurfaceVariant,
      backgroundColor: backgroundColor ?? scheme.surfaceContainerHighest,
    );
    final fraction = value?.clamp(0.0, 1.0);
    final paused = MediaQuery.disableAnimationsOf(context) && fraction == null;
    final indicator = linear
        ? MiuixLinearProgressIndicator(
            progress: fraction,
            colors: colors,
            height: strokeWidth,
          )
        : fraction == null
        ? MiuixInfiniteProgressIndicator(
            size: 26,
            color: colors.foregroundColor,
            strokeWidth: strokeWidth,
          )
        : MiuixCircularProgressIndicator(
            progress: fraction,
            colors: colors,
            strokeWidth: strokeWidth,
          );
    return Semantics(
      label: semanticsLabel ?? (fraction == null ? '正在处理' : '进度'),
      value: fraction == null ? null : '${(fraction * 100).round()}%',
      child: TickerMode(
        enabled: !paused,
        child: linear
            ? indicator
            : Center(
                heightFactor: 1,
                widthFactor: 1,
                child: FittedBox(fit: BoxFit.scaleDown, child: indicator),
              ),
      ),
    );
  }
}
