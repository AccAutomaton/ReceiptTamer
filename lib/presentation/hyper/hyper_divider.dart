import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';

/// Independently control the inset and space around a Miuix hairline.
class HyperDivider extends StatelessWidget {
  const HyperDivider({
    super.key,
    this.height = 16,
    this.thickness = MiuixDividerDefaults.thickness,
    this.indent = 0,
    this.endIndent = 0,
    this.color,
  });

  final double height;
  final double thickness;
  final double indent;
  final double endIndent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.only(start: indent, end: endIndent),
      child: SizedBox(
        height: height,
        child: Center(
          child: MiuixHorizontalDivider(
            color: color ?? AppEntityTokens.borderFor(context),
            thickness: thickness,
          ),
        ),
      ),
    );
  }
}
