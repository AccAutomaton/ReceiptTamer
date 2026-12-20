import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

/// App-specific shapes use the Miuix vector renderer. All outlines use the
/// same 24-unit grid and rounded line ends as the tab bar.
abstract final class HyperSymbols {
  static MiuixVectorIcon _symbol(
    String name,
    Path Function() draw, {
    bool solid = false,
  }) => MiuixVectorIcon(
    name: name,
    viewport: const Size.square(24),
    intrinsicSize: const Size.square(24),
    paths: [
      MiuixVectorPath(
        build: draw,
        style: solid ? PaintingStyle.fill : PaintingStyle.stroke,
        strokeWidth: 1.8,
        strokeCap: StrokeCap.round,
      ),
    ],
  );

  static Path star(double x, double y, double r) {
    final bend = r * 0.22;
    return Path()
      ..moveTo(x, y - r)
      ..cubicTo(x + bend, y - bend, x + bend, y - bend, x + r, y)
      ..cubicTo(x + bend, y + bend, x + bend, y + bend, x, y + r)
      ..cubicTo(x - bend, y + bend, x - bend, y + bend, x - r, y)
      ..cubicTo(x - bend, y - bend, x - bend, y - bend, x, y - r)
      ..close();
  }

  static Path house() => Path()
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

  static final camera = _symbol(
    'Camera',
    () => Path()
      ..moveTo(5.2, 6.7)
      ..lineTo(7, 6.7)
      ..lineTo(8.6, 4.4)
      ..quadraticBezierTo(9, 3.8, 10, 3.8)
      ..lineTo(14, 3.8)
      ..quadraticBezierTo(15, 3.8, 15.4, 4.4)
      ..lineTo(17, 6.7)
      ..lineTo(18.8, 6.7)
      ..quadraticBezierTo(22, 6.7, 22, 10)
      ..lineTo(22, 17.1)
      ..quadraticBezierTo(22, 20.4, 18.8, 20.4)
      ..lineTo(5.2, 20.4)
      ..quadraticBezierTo(2, 20.4, 2, 17.1)
      ..lineTo(2, 10)
      ..quadraticBezierTo(2, 6.7, 5.2, 6.7)
      ..close()
      ..addOval(Rect.fromCircle(center: const Offset(12, 13.3), radius: 3.55)),
  );
  static final eraser = _symbol(
    'Eraser',
    () => Path()
      ..moveTo(7.1, 20.4)
      ..lineTo(3.3, 16.6)
      ..quadraticBezierTo(1.8, 15.1, 3.3, 13.6)
      ..lineTo(13.3, 3.6)
      ..quadraticBezierTo(14.9, 2, 16.5, 3.6)
      ..lineTo(20.8, 7.9)
      ..quadraticBezierTo(22.3, 9.4, 20.8, 10.9)
      ..lineTo(11.3, 20.4)
      ..close()
      ..moveTo(7, 9.9)
      ..lineTo(14.4, 17.3)
      ..moveTo(11.3, 20.4)
      ..lineTo(21.2, 20.4),
  );
  static final calendar = _symbol(
    'Calendar',
    () => Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(3, 4.5, 21, 21),
          const Radius.circular(4),
        ),
      )
      ..moveTo(7.5, 2.5)
      ..lineTo(7.5, 6.5)
      ..moveTo(16.5, 2.5)
      ..lineTo(16.5, 6.5)
      ..moveTo(3, 10)
      ..lineTo(21, 10)
      ..moveTo(8, 15.5)
      ..lineTo(11.5, 15.5),
  );

  static final home = _symbol('Home', house);
  static final sparkle = _symbol(
    'Assistant',
    () => star(10.4, 13.7, 9.8)..addPath(star(19, 5.2, 4.2), Offset.zero),
    solid: true,
  );
  static final stop = _symbol(
    'Stop',
    () =>
        Path()
          ..addRRect(RRect.fromLTRBR(5, 5, 19, 19, const Radius.circular(3.5))),
    solid: true,
  );
  static final circle = _symbol(
    'Unselected',
    () =>
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9)),
  );
  static final slash = _symbol(
    'Off',
    () => Path()
      ..moveTo(3.2, 3.2)
      ..lineTo(20.8, 20.8),
  );
  static final code = _symbol(
    'Code',
    () => Path()
      ..moveTo(7, 7.8)
      ..lineTo(2.8, 12)
      ..lineTo(7, 16.2)
      ..moveTo(14, 4.7)
      ..lineTo(10, 19.3)
      ..moveTo(17, 7.8)
      ..lineTo(21.2, 12)
      ..lineTo(17, 16.2),
  );
  static final handset = _symbol(
    'Handset',
    () => Path()
      ..addRRect(
        RRect.fromLTRBR(5.4, 2.3, 18.6, 21.7, const Radius.circular(3.3)),
      )
      ..moveTo(10, 18.3)
      ..lineTo(14, 18.3),
  );
  static final fullSize = _symbol(
    'FullSize',
    () => Path()
      ..moveTo(4, 9.6)
      ..lineTo(4, 6)
      ..quadraticBezierTo(4, 4, 6, 4)
      ..lineTo(9.6, 4)
      ..moveTo(14.4, 4)
      ..lineTo(18, 4)
      ..quadraticBezierTo(20, 4, 20, 6)
      ..lineTo(20, 9.6)
      ..moveTo(20, 14.4)
      ..lineTo(20, 18)
      ..quadraticBezierTo(20, 20, 18, 20)
      ..lineTo(14.4, 20)
      ..moveTo(9.6, 20)
      ..lineTo(6, 20)
      ..quadraticBezierTo(4, 20, 4, 18)
      ..lineTo(4, 14.4),
  );
  static final meal = _symbol(
    'Meal',
    () => Path()
      ..moveTo(3.9, 3.3)
      ..lineTo(3.9, 8.5)
      ..cubicTo(3.9, 13.2, 10.7, 13.2, 10.7, 8.5)
      ..lineTo(10.7, 3.3)
      ..moveTo(7.3, 3.3)
      ..lineTo(7.3, 8.5)
      ..moveTo(7.3, 12)
      ..lineTo(7.3, 20.7)
      ..moveTo(18.9, 20.7)
      ..lineTo(18.9, 3.7)
      ..quadraticBezierTo(18.9, 2.7, 17.9, 3.6)
      ..quadraticBezierTo(14.4, 6.3, 14.4, 12.7)
      ..quadraticBezierTo(14.4, 14, 15.8, 14)
      ..lineTo(18.6, 14),
  );
}

class HyperOffClipper extends CustomClipper<Path> {
  const HyperOffClipper();

  @override
  Path getClip(Size size) {
    final gap = size.width * .155;
    return Path()
      ..moveTo(0, gap)
      ..lineTo(size.width - gap, size.height)
      ..lineTo(0, size.height)
      ..close()
      ..moveTo(gap, 0)
      ..lineTo(size.width, size.height - gap)
      ..lineTo(size.width, 0)
      ..close();
  }

  @override
  bool shouldReclip(HyperOffClipper oldClipper) => false;
}
