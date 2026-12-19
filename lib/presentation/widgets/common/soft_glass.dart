part of 'glass_surface.dart';

/// Only the clipped island samples the feed. The pointer light lives in the
/// foreground so it can move without repainting the list or blurring the icons.
class _SoftGlass extends StatefulWidget {
  const _SoftGlass({
    required this.radius,
    required this.fill,
    required this.sigma,
    required this.edge,
    required this.child,
  });

  final BorderRadius radius;
  final Color fill;
  final double sigma;
  final double edge;
  final Widget child;

  @override
  State<_SoftGlass> createState() => _SoftGlassState();
}

class _SoftGlassState extends State<_SoftGlass>
    with SingleTickerProviderStateMixin {
  late final _illumination = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 105),
    reverseDuration: const Duration(milliseconds: 280),
  );
  final _contact = ValueNotifier(Offset.zero);
  int? _pointer;

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _illumination.reverse();
  }

  @override
  void dispose() {
    _illumination.dispose();
    _contact.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.isDark(context);
    final animate = !MediaQuery.disableAnimationsOf(context);
    final fill = widget.fill;
    final lens = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.20, 0.68, 1],
          colors: [
            Color.alphaBlend(
              Colors.white.withValues(alpha: dark ? 0.10 : 0.30),
              fill,
            ),
            fill,
            fill.withValues(alpha: fill.a * 0.89),
            Color.alphaBlend(
              dark ? const Color(0x2B10121A) : const Color(0x32EEF4FF),
              fill,
            ),
          ],
        ),
      ),
      child: Material(type: MaterialType.transparency, child: widget.child),
    );

    return Listener(
      onPointerDown: animate
          ? (event) {
              _pointer = event.pointer;
              _contact.value = event.localPosition;
              _illumination.forward();
            }
          : null,
      onPointerMove: animate
          ? (event) {
              if (event.pointer == _pointer) {
                _contact.value = event.localPosition;
              }
            }
          : null,
      onPointerUp: _release,
      onPointerCancel: _release,
      child: ClipRRect(
        borderRadius: widget.radius,
        child: CustomPaint(
          foregroundPainter: _TouchHighlight(
            radius: widget.radius,
            dark: dark,
            intensity: widget.edge,
            contact: _contact,
            light: _illumination,
          ),
          child: widget.sigma == 0
              ? lens
              : BackdropFilter(
                  filter: ui.ImageFilter.blur(
                    sigmaX: widget.sigma,
                    sigmaY: widget.sigma,
                  ),
                  child: lens,
                ),
        ),
      ),
    );
  }
}

class _TouchHighlight extends CustomPainter {
  _TouchHighlight({
    required this.radius,
    required this.dark,
    required this.intensity,
    required this.contact,
    required this.light,
  }) : super(repaint: Listenable.merge([contact, light]));

  final BorderRadius radius;
  final bool dark;
  final double intensity;
  final ValueNotifier<Offset> contact;
  final Animation<double> light;

  @override
  void paint(Canvas canvas, Size size) {
    if (light.value == 0 || intensity <= 0 || size.isEmpty) return;
    final bounds = Offset.zero & size;
    final shape = radius.toRRect(bounds).scaleRadii();
    final point = contact.value;
    final glow = Colors.white.withValues(
      alpha: (dark ? 0.43 : 0.98) * intensity * light.value,
    );
    final brush = ui.Gradient.radial(point, size.height * 1.5, [
      glow,
      const Color(0x00FFFFFF),
    ]);
    canvas.drawRRect(
      shape.deflate(2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..shader = brush,
    );
    canvas.drawCircle(
      point,
      size.height,
      Paint()
        ..shader = ui.Gradient.radial(point, size.height, [
          Colors.white.withValues(alpha: 0.14 * light.value * intensity),
          const Color(0x00FFFFFF),
        ]),
    );
  }

  @override
  bool shouldRepaint(_TouchHighlight oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.dark != dark ||
      oldDelegate.intensity != intensity ||
      oldDelegate.contact != contact ||
      oldDelegate.light != light;
}
