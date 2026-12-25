import 'package:material_ui/material_ui.dart';

/// The receipt pair is part of the pending-orders button, not another action.
class ReceiptIllustration extends StatelessWidget {
  const ReceiptIllustration({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _ReceiptsPainter(
          Theme.of(context).brightness == Brightness.dark,
        ),
      ),
    );
  }
}

class _ReceiptsPainter extends CustomPainter {
  const _ReceiptsPainter(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.shortestSide / 360);
    canvas.drawOval(
      const Rect.fromLTWH(74, 310, 254, 32),
      Paint()
        ..color = dark ? const Color(0x72040B1B) : const Color(0x513482F4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
    _drawBack(canvas);
    _drawFront(canvas);
    _drawLinks(canvas);
    canvas.restore();
  }

  void _drawBack(Canvas canvas) {
    canvas.save();
    canvas.translate(14, 72);
    canvas.rotate(-.28);
    final paper = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 192, 229),
          const Radius.circular(28),
        ),
      );
    _drawPaper(
      canvas,
      paper,
      dark
          ? const [Color(0xFF5BBBE7), Color(0xFF2266AC), Color(0xFF193865)]
          : const [Color(0xFFC8EFFF), Color(0xFF8BCCFF), Color(0xFF639FEE)],
    );
    _drawLines(
      canvas,
      const [125, 106, 82],
      const [Color(0x40FFFFFF), Color(0x13FFFFFF)],
    );
    canvas.restore();
  }

  void _drawFront(Canvas canvas) {
    // A slightly skewed sheet with a soft, torn edge.
    final paper = Path()
      ..moveTo(119, 86)
      ..cubicTo(124, 67, 137, 56, 156, 59)
      ..lineTo(299, 77)
      ..cubicTo(317, 79, 325, 92, 320, 110)
      ..lineTo(258, 321)
      ..quadraticBezierTo(254, 335, 244, 332);
    for (var i = 0; i < 4; i++) {
      paper
        ..relativeCubicTo(-9, -1, -9, -13, -18, -14)
        ..relativeCubicTo(-8, -1, -14, 10, -24, 7);
    }
    paper
      ..quadraticBezierTo(58, 301, 63, 283)
      ..close();
    canvas.drawPath(
      paper.shift(const Offset(1, 11)),
      Paint()
        ..color = dark ? const Color(0x70071734) : const Color(0x304281EA)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
    _drawPaper(
      canvas,
      paper,
      dark
          ? const [Color(0xFFB0D9FF), Color(0xFF648BC2), Color(0xFF86B2E4)]
          : const [Color(0xFFF8FEFF), Color(0xFFD2E6FC), Color(0xFFF5FAFF)],
    );
    canvas.save();
    canvas.translate(120, 63);
    canvas.rotate(.13);
    _drawLines(
      canvas,
      const [138, 118, 91],
      dark
          ? const [Color(0xBBD8F5FF), Color(0x77C7E9FF)]
          : const [Color(0xB39FD3FF), Color(0xDF88BBFF)],
    );
    canvas.restore();
  }

  void _drawPaper(Canvas canvas, Path path, List<Color> colors) {
    final bounds = path.getBounds();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ).createShader(bounds),
    );
    canvas.save();
    canvas.clipPath(path);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 13
        ..color = Colors.white.withValues(alpha: dark ? .28 : .82)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    canvas.restore();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.3
        ..color = Colors.white.withValues(alpha: dark ? .52 : .87),
    );
  }

  void _drawLines(Canvas canvas, List<double> widths, List<Color> colors) {
    final ink = Paint()
      ..shader = LinearGradient(
        colors: colors,
      ).createShader(const Rect.fromLTWH(24, 0, 150, 190));
    for (final (index, width) in widths.indexed) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(28 - index * 7, 50 + index * 44, width, 20),
          const Radius.circular(10),
        ),
        ink,
      );
    }
  }

  void _drawLinks(Canvas canvas) {
    final left = Path()
      ..moveTo(278, 318)
      ..cubicTo(274, 325, 260, 328, 244, 331)
      ..cubicTo(206, 338, 197, 284, 233, 277)
      ..lineTo(256, 272)
      ..quadraticBezierTo(273, 269, 281, 280);
    final right = Path()
      ..moveTo(265, 261)
      ..cubicTo(271, 244, 291, 243, 301, 241)
      ..cubicTo(337, 236, 345, 288, 311, 295)
      ..lineTo(286, 300)
      ..quadraticBezierTo(267, 303, 258, 291);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xAAEBFCFF)
      ..strokeWidth = 20;
    final enamel = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 16
      ..shader = const LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: [Color(0xFF45C1FF), Color(0xFF4299FF), Color(0xFF4463FF)],
      ).createShader(const Rect.fromLTRB(210, 236, 335, 336));
    final highlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 8
      ..color = const Color(0x60BCEBFF)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    for (final link in [left, right]) {
      canvas.drawPath(link, edge);
      canvas.drawPath(link, enamel);
      canvas.drawPath(link, highlight);
    }
  }

  @override
  bool shouldRepaint(_ReceiptsPainter oldDelegate) => dark != oldDelegate.dark;
}
