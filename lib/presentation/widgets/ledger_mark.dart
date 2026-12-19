import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/date_formatter.dart';

/// A visual index for the meal period stored with each order. Unknown periods
/// use a receipt, never an inferred time of day.
enum LedgerMark {
  breakfast(Color(0xFFF88B13)),
  lunch(Color(0xFF0AAD87)),
  dinner(Color(0xFF4178FF)),
  order(Color(0xFF4A88FF)),
  invoice(Color(0xFFFF693C));

  const LedgerMark(this.color);
  final Color color;

  static LedgerMark forMeal(String? meal) =>
      switch (DateFormatter.mealTimeFromString(meal)) {
        MealTime.breakfast => breakfast,
        MealTime.lunch => lunch,
        MealTime.dinner => dinner,
        null => order,
      };
}

class LedgerGlyph extends StatelessWidget {
  const LedgerGlyph(this.mark, {super.key, this.diameter = 42});
  final LedgerMark mark;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = dark ? Color.lerp(mark.color, Colors.white, .2)! : mark.color;
    final glyph = switch (mark) {
      LedgerMark.invoice => MiuixIcons.os4.coupon,
      LedgerMark.order => MiuixIcons.os4.notes,
      _ => null,
    };
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: dark ? .18 : .105),
        ),
        child: SizedBox.square(
          dimension: diameter,
          child: Center(
            child: glyph != null
                ? MiuixIcon(vector: glyph, size: diameter * .59, tint: color)
                : CustomPaint(
                    size: Size.square(diameter * .61),
                    painter: _MealMark(mark, color),
                  ),
          ),
        ),
      ),
    );
  }
}

class _MealMark extends CustomPainter {
  const _MealMark(this.mark, this.color);
  final LedgerMark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final ink = Paint()
      ..color = color
      ..strokeWidth = 1.85
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = color.withValues(alpha: .16);
    void draw(Path path) {
      canvas.drawPath(path, fill);
      canvas.drawPath(path, ink);
    }

    switch (mark) {
      case LedgerMark.breakfast:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(14, 9, 8, 6.3),
            const Radius.circular(3),
          ),
          ink,
        );
        draw(
          Path()
            ..moveTo(3, 8)
            ..lineTo(17, 8)
            ..lineTo(17, 12)
            ..cubicTo(17, 20, 3, 20, 3, 12)
            ..close(),
        );
        canvas.drawLine(const Offset(4, 20.6), const Offset(17, 20.6), ink);
        canvas.drawPath(
          Path()
            ..moveTo(8, 5)
            ..lineTo(7.5, 3)
            ..moveTo(12, 5)
            ..lineTo(11.5, 3),
          ink,
        );
      case LedgerMark.lunch:
        canvas.drawPath(
          Path()
            ..moveTo(5, 11)
            ..quadraticBezierTo(7, 6, 12, 8)
            ..moveTo(10, 10)
            ..quadraticBezierTo(16, 6, 19, 11),
          ink,
        );
        canvas.drawPath(
          Path()
            ..moveTo(11, 10)
            ..lineTo(19, 2.5)
            ..moveTo(14, 10)
            ..lineTo(22, 5.5),
          ink,
        );
        draw(
          Path()
            ..moveTo(2.2, 11)
            ..lineTo(21.8, 11)
            ..cubicTo(20.2, 22.2, 3.8, 22.2, 2.2, 11)
            ..close(),
        );
        canvas.drawLine(const Offset(8.5, 21), const Offset(15.5, 21), ink);
      case LedgerMark.dinner:
        draw(
          Path()
            ..moveTo(3, 16)
            ..cubicTo(3, 3, 21, 3, 21, 16)
            ..close(),
        );
        canvas.drawPath(
          Path()
            ..moveTo(12, 6)
            ..lineTo(12, 4)
            ..moveTo(10.4, 3.5)
            ..lineTo(13.6, 3.5)
            ..moveTo(1.5, 16)
            ..lineTo(22.5, 16)
            ..moveTo(4.5, 19)
            ..lineTo(19.5, 19),
          ink,
        );
        canvas.drawPath(
          Path()
            ..moveTo(7.4, 12.4)
            ..quadraticBezierTo(8, 10.7, 9.8, 10),
          ink,
        );
      case LedgerMark.order || LedgerMark.invoice:
        break;
    }
  }

  @override
  bool shouldRepaint(_MealMark oldDelegate) =>
      oldDelegate.mark != mark || oldDelegate.color != color;
}
