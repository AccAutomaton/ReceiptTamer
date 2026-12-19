import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';

/// A common rounded tile for the app's file, assistant and settings actions.
class FeatureIcon extends StatelessWidget {
  const FeatureIcon(
    this.icon, {
    super.key,
    required this.color,
    this.size = 34,
  });
  final IconData icon;
  final Color color;
  final double size;

  static const blue = Color(0xFF246FFF);
  static const jade = Color(0xFF0AA379);
  static const orange = Color(0xFFF88922);
  static const indigo = Color(0xFF7254ED);
  static const slate = Color(0xFF606776);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      shape: MiuixSquircleBorder(cornerRadius: size * .33),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.lerp(color, Colors.white, 0.2)!, color],
      ),
    ),
    child: SizedBox.square(
      dimension: size,
      child: Center(
        child: HyperIcon(icon, size: size * .61, color: Colors.white),
      ),
    ),
  );
}
