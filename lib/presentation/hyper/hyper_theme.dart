import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';

/// Bind Miuix to the active route theme. A light-only fallback would leave
/// overlays and disabled controls unreadable in night mode.
class HyperTheme extends StatelessWidget {
  const HyperTheme({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final native = MiuixThemeData.of(theme.brightness);
    final system = native.textStyles;
    TextStyle type(TextStyle base, {bool heading = false}) => base.copyWith(
      fontFamily: heading
          ? AppTypography.displayFamily
          : AppTypography.bodyFamily,
      fontFamilyFallback: AppTypography.fontFallback,
      fontWeight: heading ? FontWeight.w500 : base.fontWeight,
    );
    return MiuixTheme(
      data: native.copyWith(
        colors: native.colors.copy(
          primary: scheme.primary,
          primaryVariant: scheme.primary,
          onPrimary: scheme.onPrimary,
          error: scheme.error,
          onBackground: scheme.onSurface,
          surface: scheme.surface,
          onSurface: scheme.onSurface,
          onSurfaceVariantSummary: scheme.onSurfaceVariant,
          surfaceVariant: AppEntityTokens.fillFor(context),
        ),
        fontWeightAdjustment: MediaQuery.boldTextOf(context) ? 100 : 0,
        textStyles: system.copy(
          main: type(system.main),
          paragraph: type(system.paragraph),
          body1: type(system.body1),
          body2: type(system.body2),
          button: type(system.button, heading: true),
          footnote1: type(system.footnote1),
          footnote2: type(system.footnote2),
          headline1: type(system.headline1, heading: true),
          headline2: type(system.headline2, heading: true),
          title1: type(system.title1, heading: true),
          title2: type(system.title2, heading: true),
          title3: type(system.title3, heading: true),
          title4: type(system.title4, heading: true),
        ),
      ),
      child: child,
    );
  }
}
