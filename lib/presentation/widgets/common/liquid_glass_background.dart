import 'package:material_ui/material_ui.dart';

/// Let solid content and translucent controls share one quiet canvas.
class LiquidGlassBackground extends StatelessWidget {
  const LiquidGlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.surface,
            Color.lerp(colors.surface, colors.surfaceContainerHighest, 0.19)!,
          ],
        ),
      ),
      child: BackdropGroup(child: child),
    );
  }
}
