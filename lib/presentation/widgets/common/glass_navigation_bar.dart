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
  static const double gap = 10;

  static bool _compact(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= 360;

  static double _height(BuildContext context) =>
      _compact(context) ? compactIslandHeight : islandHeight;

  static double _bottom(BuildContext context) => MediaQuery.viewPaddingOf(
    context,
  ).bottom.clamp(_compact(context) ? 12.0 : 14.0, double.infinity);

  /// Reserve this only at the end of a scrollable so its last row clears
  /// the island. The viewport itself continues behind the glass.
  static double scrollClearance(BuildContext context) =>
      _height(context) + _bottom(context) + gap;

  /// FloatingOverlayLayout already adds the system inset to its margins.
  static double overlayMargin(BuildContext context) =>
      scrollClearance(context) - MediaQuery.viewPaddingOf(context).bottom;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = (width * 0.066).clamp(12.0, 32.0);
    final bottom = _bottom(context);
    final surface = Theme.of(context).colorScheme.surface;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        // Protect the system gesture handle only. The glass above it must
        // still sample the feed, including the gap between adjacent rows.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottom + 6,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    surface.withValues(alpha: 0),
                    surface.withValues(alpha: 0.62),
                    surface.withValues(alpha: 0.84),
                  ],
                  stops: const [0, 0.55, 1],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          minimum: EdgeInsets.fromLTRB(horizontal, 0, horizontal, bottom),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SizedBox(
              key: const ValueKey('main_bottom_dock'),
              width: double.infinity,
              height: _height(context),
              child: RepaintBoundary(child: _buildIsland(context)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIsland(BuildContext context) {
    return GlassSurface(
      key: const ValueKey('glass_nav_island'),
      borderRadius: BorderRadius.circular(AppRadii.nav),
      fillColor: AppGlassTokens.navigationFillFor(context),
      blurSigma: AppGlassTokens.navigationBlur,
      preset: GlassSurfacePreset.navigation,
      padding: const EdgeInsets.all(6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _NavigationIndicator(selectedIndex: selectedIndex),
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
    );
  }
}

class _NavigationIndicator extends StatelessWidget {
  const _NavigationIndicator({required this.selectedIndex});
  final int selectedIndex;

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.isDark(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return AnimatedAlign(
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
            color: highContrast ? Theme.of(context).colorScheme.primary : null,
            gradient: highContrast
                ? null
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: dark
                        ? const [Color(0x8A4F6994), Color(0x6B385180)]
                        : const [Color(0xC0DBEAFF), Color(0x98C3DCFF)],
                  ),
            borderRadius: BorderRadius.circular(AppRadii.nav),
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
    final highContrast = MediaQuery.highContrastOf(context);
    final foreground = selected
        ? highContrast
              ? colors.onPrimary
              : AppPalette.isDark(context)
              ? const Color(0xFFBBDCFF)
              : const Color(0xFF004CC4)
        : colors.onSurface;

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
                      ? highContrast && selected
                            ? Icon(
                                Icons.auto_awesome_rounded,
                                color: foreground,
                                size: 22,
                              )
                            : const AssistantSymbol()
                      : CustomPaint(
                          painter: _NavigationSymbol(
                            destination,
                            foreground,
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
