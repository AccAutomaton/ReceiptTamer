import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

part 'navigation_symbols.dart';

/// Branch order is shared with the router. Adding a tab cannot silently change
/// which page another tab opens.
enum MainDestination {
  home('/', '首页'),
  orders('/orders', '订单'),
  assistant('/assistant', '助手'),
  invoices('/invoices', '发票'),
  export('/export', '报销');

  const MainDestination(this.path, this.label);

  final String path;
  final String label;
}

class GlassNavigationBar extends StatelessWidget {
  const GlassNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  }) : assert(
         selectedIndex >= 0 && selectedIndex < MainDestination.values.length,
       );

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  static const double islandHeight = AppGlassTokens.navHeight;
  static const double compactIslandHeight = 64;
  static const double contentFadeGap = 8;

  static bool _compact(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= 360;

  static double _height(BuildContext context) =>
      _compact(context) ? compactIslandHeight : islandHeight;

  static double _bottom(BuildContext context) => _compact(context) ? 10 : 12;

  /// Match SafeArea's minimum and leave enough room for scroll fades.
  static double contentFadeInset(BuildContext context) {
    final minimum = _bottom(context);
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    return _height(context) +
        (safe > minimum ? safe : minimum) +
        contentFadeGap;
  }

  @override
  Widget build(BuildContext context) {
    final horizontal = _compact(context) ? 12.0 : 14.0;
    return SafeArea(
      top: false,
      minimum: EdgeInsets.fromLTRB(horizontal, 0, horizontal, _bottom(context)),
      child: SizedBox(
        key: const ValueKey('main_bottom_dock'),
        width: double.infinity,
        height: _height(context),
        child: RepaintBoundary(
          child: GlassSurface(
            key: const ValueKey('glass_nav_island'),
            borderRadius: BorderRadius.circular(AppRadii.nav),
            fillColor: AppGlassTokens.panelFillFor(context),
            blurSigma: AppGlassTokens.blurSigma,
            preset: GlassSurfacePreset.navigation,
            padding: const EdgeInsets.all(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedAlign(
                  alignment: AlignmentDirectional(
                    2 * selectedIndex / (MainDestination.values.length - 1) - 1,
                    0,
                  ),
                  duration: AppMotion.adaptive(context, AppMotion.emphasized),
                  curve: AppMotion.curve,
                  child: FractionallySizedBox(
                    widthFactor: 1 / MainDestination.values.length,
                    heightFactor: 1,
                    child: DecoratedBox(
                      key: const ValueKey('navigation-selection'),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(
                          alpha: AppPalette.isDark(context) ? 0.18 : 0.095,
                        ),
                        borderRadius: BorderRadius.circular(AppRadii.nav),
                      ),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final destination in MainDestination.values)
                      Expanded(
                        child: _NavButton(
                          key: ValueKey('glass_nav_${destination.name}'),
                          destination: destination,
                          selected: destination.index == selectedIndex,
                          onTap: () => onDestinationSelected(destination.index),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    super.key,
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final MainDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final assistant = destination == MainDestination.assistant;
    final radius = BorderRadius.circular(AppRadii.nav);
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 16;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      hint: assistant ? '打开单据助手对话' : null,
      onTap: onTap,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.adaptive(context, AppMotion.fast),
        curve: AppMotion.curve,
        decoration: BoxDecoration(borderRadius: radius),
        transformAlignment: Alignment.center,
        transform: Matrix4.diagonal3Values(
          selected ? 1.035 : 1,
          selected ? 1.035 : 1,
          1,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox.square(
                  dimension: largeText
                      ? 22
                      : assistant
                      ? 27
                      : 24,
                  child: assistant
                      ? const AssistantSymbol()
                      : CustomPaint(
                          painter: _NavigationSymbol(
                            destination,
                            selected ? colors.primary : colors.onSurface,
                            selected,
                          ),
                        ),
                ),
                const SizedBox(height: 2),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: foreground,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
