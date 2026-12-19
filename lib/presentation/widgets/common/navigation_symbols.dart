part of 'glass_navigation_bar.dart';

/// The same four-point highlight is used in the tab and the conversation.
class AssistantSymbol extends StatelessWidget {
  const AssistantSymbol({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _SparkPainter(AppPalette.isDark(context)),
  );
}

class _SparkPainter extends CustomPainter {
  const _SparkPainter(this.dark);
  final bool dark;

  static Path _star(double x, double y, double r) {
    final bend = r * 0.22;
    return Path()
      ..moveTo(x, y - r)
      ..cubicTo(x + bend, y - bend, x + bend, y - bend, x + r, y)
      ..cubicTo(x + bend, y + bend, x + bend, y + bend, x, y + r)
      ..cubicTo(x - bend, y + bend, x - bend, y + bend, x - r, y)
      ..cubicTo(x - bend, y - bend, x - bend, y - bend, x, y - r)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    const ink = [Color(0xFF0EBFF6), Color(0xFF126AFF), Color(0xFF8359FF)];
    const light = [Color(0xFF82F4FF), Color(0xFF74ACFF), Color(0xFFC0A0FF)];
    canvas.save();
    canvas.scale(size.width / 28, size.height / 28);
    final colors = dark ? light : ink;
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors,
    );
    final paint = Paint()
      ..shader = gradient.createShader(const Rect.fromLTWH(4, 6, 18, 18));
    final stars = _star(12.3, 15.7, 10.3)
      ..addPath(_star(22, 5.8, 4.1), Offset.zero);
    canvas.drawPath(stars, paint);
    canvas.drawPath(
      stars,
      paint
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.6,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SparkPainter oldDelegate) => oldDelegate.dark != dark;
}

/// Rounded line icons share a 24-unit grid and use the same optical stroke.
class _NavigationSymbol extends CustomPainter {
  const _NavigationSymbol(this.tab, this.color, this.selected);
  final MainDestination tab;
  final Color color;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = selected ? 2 : 1.8
      ..color = color;
    final path = Path();
    switch (tab) {
      case MainDestination.home:
        path
          ..moveTo(3, 10.3)
          ..quadraticBezierTo(3, 9, 4.4, 8)
          ..lineTo(10.4, 3.3)
          ..quadraticBezierTo(12, 2, 13.6, 3.3)
          ..lineTo(19.6, 8)
          ..quadraticBezierTo(21, 9, 21, 10.3)
          ..lineTo(21, 17.6)
          ..quadraticBezierTo(21, 21, 17.6, 21)
          ..lineTo(6.4, 21)
          ..quadraticBezierTo(3, 21, 3, 17.6)
          ..close()
          ..moveTo(9, 16.8)
          ..lineTo(15, 16.8);
      case MainDestination.orders:
        path
          ..moveTo(4.4, 20.7)
          ..lineTo(4.4, 6)
          ..quadraticBezierTo(4.4, 3, 7.5, 3)
          ..lineTo(16.5, 3)
          ..quadraticBezierTo(19.6, 3, 19.6, 6)
          ..lineTo(19.6, 20.7)
          ..lineTo(15.8, 18.7)
          ..lineTo(12, 20.7)
          ..lineTo(8.2, 18.7)
          ..close()
          ..moveTo(8.5, 8.3)
          ..lineTo(15.5, 8.3)
          ..moveTo(8.5, 12.5)
          ..lineTo(13.4, 12.5);
      case MainDestination.invoices:
        path
          ..addRRect(
            RRect.fromLTRBR(2.5, 4.6, 21.5, 19.4, const Radius.circular(3)),
          )
          ..moveTo(6.7, 9.1)
          ..lineTo(12, 9.1)
          ..moveTo(6.7, 13.5)
          ..lineTo(10, 13.5)
          ..addOval(
            Rect.fromCircle(center: const Offset(16.5, 13.6), radius: 1.6),
          );
      case MainDestination.export:
        path
          ..addRRect(
            RRect.fromLTRBR(2.5, 6.6, 21.5, 20.5, const Radius.circular(3.2)),
          )
          ..moveTo(8.2, 6.4)
          ..quadraticBezierTo(8.2, 3, 10.4, 3)
          ..lineTo(13.6, 3)
          ..quadraticBezierTo(15.8, 3, 15.8, 6.4)
          ..moveTo(2.8, 11.6)
          ..quadraticBezierTo(12, 15, 21.2, 11.6)
          ..moveTo(12, 12.6)
          ..lineTo(12, 14.7);
      case MainDestination.assistant:
        break;
    }
    canvas.drawPath(path, pen);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NavigationSymbol oldDelegate) =>
      oldDelegate.tab != tab ||
      oldDelegate.color != color ||
      oldDelegate.selected != selected;
}
