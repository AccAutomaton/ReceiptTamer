import 'package:material_ui/material_ui.dart';

class DocumentGlyph extends StatelessWidget {
  const DocumentGlyph({super.key, required this.color, this.format = 'PDF'});
  final String format;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DocumentPainter(color),
    child: SizedBox(
      width: 30,
      height: 35,
      child: Align(
        alignment: const Alignment(0, 0.48),
        child: Text(
          format,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

class _DocumentPainter extends CustomPainter {
  const _DocumentPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(6, 0)
      ..lineTo(20, 0)
      ..lineTo(30, 10)
      ..lineTo(30, 29)
      ..quadraticBezierTo(30, 35, 24, 35)
      ..lineTo(6, 35)
      ..quadraticBezierTo(0, 35, 0, 29)
      ..lineTo(0, 6)
      ..quadraticBezierTo(0, 0, 6, 0)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(color, Colors.white, 0.26)!,
            color,
            Color.lerp(color, Colors.black, 0.12)!,
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      Path()
        ..moveTo(20, 0)
        ..lineTo(20, 6)
        ..quadraticBezierTo(20, 10, 24, 10)
        ..lineTo(30, 10)
        ..close(),
      Paint()..color = const Color(0x98FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_DocumentPainter oldDelegate) =>
      oldDelegate.color != color;
}
