import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

/// Branch order is shared with the router. Adding a tab cannot silently change
/// which page another tab opens.
enum MainDestination {
  home('/', '首页', Icons.home_outlined, Icons.home_rounded),
  orders(
    '/orders',
    '订单',
    Icons.receipt_long_outlined,
    Icons.receipt_long_rounded,
  ),
  assistant(
    '/assistant',
    '助手',
    Icons.auto_awesome_rounded,
    Icons.auto_awesome_rounded,
  ),
  invoices(
    '/invoices',
    '发票',
    Icons.description_outlined,
    Icons.description_rounded,
  ),
  export(
    '/export',
    '报销',
    Icons.inventory_2_outlined,
    Icons.inventory_2_rounded,
  );

  const MainDestination(this.path, this.label, this.icon, this.selectedIcon);

  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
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

  static const double islandHeight = 72;
  static const double compactIslandHeight = 68;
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
            borderRadius: BorderRadius.circular(28),
            fillColor: AppGlassTokens.panelFillFor(context),
            blurSigma: 10,
            preset: GlassSurfacePreset.navigation,
            padding: const EdgeInsets.all(6),
            child: Row(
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
    final radius = BorderRadius.circular(22);
    final foreground = selected
        ? (assistant ? colors.onPrimary : colors.primary)
        : colors.onSurfaceVariant;
    final fill = selected
        ? (assistant ? colors.primary : AppPalette.selectedFillFor(context))
        : Colors.transparent;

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
        decoration: BoxDecoration(color: fill, borderRadius: radius),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (assistant)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: SizedBox(
                      width: 52,
                      height: 28,
                      child: Icon(
                        destination.icon,
                        color: colors.onPrimary,
                        size: 22,
                      ),
                    ),
                  )
                else
                  Icon(
                    selected ? destination.selectedIcon : destination.icon,
                    size: 23,
                    color: foreground,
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
                            ? FontWeight.w700
                            : FontWeight.w500,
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
