import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_symbols.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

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
  static const double compactIslandHeight = 60;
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
          child: const GestureAreaFade(),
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
    final colors = Theme.of(context).colorScheme;
    final solid = MediaQuery.highContrastOf(context);
    final dark = AppPalette.isDark(context);
    final active = solid
        ? colors.onPrimary
        : dark
        ? const Color(0xFFADD2FF)
        : const Color(0xFF0458CF);

    final nav = MiuixGlassNavigationBar(
      height: _height(context),
      selectedIndex: selectedIndex,
      onSelect: onDestinationSelected,
      alpha: AppGlassTokens.navigationFillFor(context).a,
      // The enclosing glass supplies the reflection and high-contrast outline.
      showStroke: false,
      shadow: null,
      selectedColor: active,
      unselectedColor: colors.onSurface,
      indicatorColor: solid
          ? colors.primary
          : colors.primary.withValues(alpha: dark ? .22 : .11),
      indicatorPressedColor: solid
          ? colors.primary
          : colors.primary.withValues(alpha: .24),
      items: [
        for (final tab in MainDestination.values)
          MiuixGlassNavigationItem(
            label: tab.label,
            icon: Center(
              child: SizedBox.square(
                dimension: tab == MainDestination.assistant ? 27 : 24,
                child: tab == MainDestination.assistant
                    ? (solid && tab.index == selectedIndex
                          ? HyperIcon(Icons.auto_awesome_rounded, color: active)
                          : const AssistantSymbol())
                    : CustomPaint(
                        painter: _NavigationSymbol(
                          tab,
                          tab.index == selectedIndex
                              ? active
                              : colors.onSurface,
                          tab.index == selectedIndex,
                        ),
                      ),
              ),
            ),
          ),
      ],
    );

    // Keep sampling live during kinetic scrolling. A full-screen
    // MiuixLayerBackdropCapture would snapshot every frame on the UI thread.
    return GlassSurface(
      key: const ValueKey('glass_nav_island'),
      borderRadius: BorderRadius.circular(AppRadii.nav),
      preset: GlassSurfacePreset.navigation,
      blurSigma: AppGlassTokens.navigationBlur,
      fillColor: Colors.transparent,
      edgeIntensity: .84,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Miuix measures the system font scale at 1sp for its 11/16sp labels.
          ExcludeSemantics(
            child: AppTypography.preserveOriginalSize(child: nav),
          ),
          // Miuix handles sliding across tabs. Retain full-height screen
          // reader targets and the app's tap-again shortcut for the active tab.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final tab in MainDestination.values)
                  Expanded(
                    child: Semantics(
                      key: ValueKey('glass_nav_${tab.name}'),
                      container: true,
                      button: true,
                      selected: tab.index == selectedIndex,
                      label: tab.label,
                      hint: tab == MainDestination.assistant
                          ? '打开单据助手对话'
                          : null,
                      onTap: () => onDestinationSelected(tab.index),
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        excludeFromSemantics: true,
                        onTap: tab.index == selectedIndex
                            ? () => onDestinationSelected(tab.index)
                            : null,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
