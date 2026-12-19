import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

import '../../widgets/common/glass_navigation_bar.dart';

/// The same mark as the middle destination, framed by two translucent arcs.
/// Only the entrance moves. It doesn't run a ticker behind other tabs.
class AssistantAura extends StatelessWidget {
  const AssistantAura({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.isDark(context);
    final quiet =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.highContrastOf(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: height * 1.55,
          height: height,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: quiet ? 1 : 0, end: 1),
            curve: Curves.easeOutCubic,
            duration: quiet ? Duration.zero : const Duration(milliseconds: 650),
            builder: (context, t, child) => CustomPaint(
              painter: _AuraPainter(dark, t),
              child: Center(
                child: Transform.scale(scale: .86 + .14 * t, child: child),
              ),
            ),
            child: AssistantSymbol(size: height * .42),
          ),
        ),
      ),
    );
  }
}

class _AuraPainter extends CustomPainter {
  const _AuraPainter(this.dark, this.t);
  final bool dark;
  final double t;
  static const _blue = Color(0xFF3483FF);
  static const _ice = Color(0xFF53DAFF);
  static const _violet = Color(0xFF897AFF);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.height / 180);
    final face = Rect.fromCircle(center: Offset.zero, radius: 63);
    final highlight = dark ? const Color(0xFFAEDEFF) : Colors.white;
    final glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 19)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          _ice.withValues(alpha: .40),
          _blue.withValues(alpha: .23),
          _violet.withValues(alpha: .34),
        ],
      ).createShader(face);
    canvas.drawOval(face.shift(const Offset(2, 8)), glow);
    canvas.drawOval(
      face,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.13, -.24),
          radius: .72,
          colors: dark
              ? const [Color(0xFF17203E), Color(0xCC213657), Color(0x664CAEFF)]
              : const [Color(0xFFFFFFFF), Color(0xEDF1FAFF), Color(0x70FFFFFF)],
        ).createShader(face),
    );
    canvas.drawOval(
      face,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = SweepGradient(
          colors: [
            highlight.withValues(alpha: 0),
            highlight.withValues(alpha: .95),
            _blue.withValues(alpha: .12),
            highlight,
            highlight.withValues(alpha: 0),
          ],
        ).createShader(face),
    );

    void ribbon(double angle, double radius, double skew, List<Color> colors) {
      canvas.save();
      canvas.rotate(angle);
      final bounds = Rect.fromCenter(
        center: Offset.zero,
        width: radius * 2,
        height: 132,
      );
      final rim = Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(bounds)
        ..addOval(
          Rect.fromCenter(
            center: Offset(skew, -2),
            width: radius * 2 - 19,
            height: 124,
          ),
        );
      final brush = SweepGradient(
        colors: colors,
        stops: const [0, .12, .31, .53, .74, .93, 1],
      );
      canvas.drawPath(rim, Paint()..shader = brush.createShader(bounds));
      canvas.drawPath(
        rim,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .9
          ..shader = SweepGradient(
            colors: [
              highlight.withValues(alpha: .92),
              highlight.withValues(alpha: .04),
              highlight,
              highlight.withValues(alpha: .08),
              highlight.withValues(alpha: .92),
            ],
          ).createShader(bounds),
      );
      canvas.restore();
    }

    final lift = (1 - t) * .52;
    ribbon(.57 + lift, 85, 8, [
      const Color(0x70BDA4FF),
      const Color(0x9E8082FF),
      const Color(0x1B8DDCFF),
      const Color(0x905AD8FF),
      const Color(0x3353ACFF),
      const Color(0x008F70FF),
      const Color(0x70BDA4FF),
    ]);
    ribbon(-.45 - lift, 92, -8, [
      const Color(0x446ED8FF),
      const Color(0x00F5FFFF),
      const Color(0x7A659EFF),
      const Color(0xC05DE5FF),
      const Color(0x2396A9FF),
      const Color(0xB986BFFF),
      const Color(0x446ED8FF),
    ]);
    for (final (r, angle, color, d) in <(double, double, Color, double)>[
      (87, math.pi - .45, _ice, 3.6),
      (88, -.49, _blue, 3.0),
      (96, .22, _violet, 1.9),
    ]) {
      final center = Offset.fromDirection(angle - lift, r);
      canvas.drawCircle(
        center,
        d,
        Paint()..color = color.withValues(alpha: .75),
      );
      canvas.drawCircle(
        center - Offset(d * .3, d * .3),
        d * .38,
        Paint()..color = Colors.white,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AuraPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.dark != dark;
}
