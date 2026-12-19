import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

Future<T?> showGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.34),
    builder: builder,
  );
}

/// Shows existing page content inside the shared floating glass sheet.
///
/// This intentionally mirrors the native bottom-sheet defaults used by the
/// legacy screens: the nearest navigator is used unless explicitly overridden,
/// dismiss/drag behavior is unchanged, and the builder receives the sheet
/// route's context. Only the route material and visual wrapper are replaced.
Future<T?> showGlassContentBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  ShapeBorder? shape,
  bool isScrollControlled = false,
  bool avoidKeyboard = false,
  bool useRootNavigator = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.34),
    shape: shape,
    builder: (sheetContext) {
      final content = GlassBottomSheet(
        shape: shape,
        child: builder(sheetContext),
      );
      if (!avoidKeyboard) return content;
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: MediaQuery.removeViewInsets(
          context: sheetContext,
          removeBottom: true,
          child: content,
        ),
      );
    },
  );
}

class GlassBottomSheet extends StatelessWidget {
  const GlassBottomSheet({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 10, 16, 16),
    this.shape,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final ShapeBorder? shape;

  @override
  Widget build(BuildContext context) {
    final sheetShape = shape;
    final requestedRadius = sheetShape is RoundedRectangleBorder
        ? sheetShape.borderRadius.resolve(Directionality.of(context))
        : null;
    const fallbackRadius = Radius.circular(AppRadii.sheet);
    final topLeft = requestedRadius?.topLeft ?? fallbackRadius;
    final topRight = requestedRadius?.topRight ?? fallbackRadius;
    final borderRadius = BorderRadius.only(
      topLeft: topLeft == Radius.zero ? fallbackRadius : topLeft,
      topRight: topRight == Radius.zero ? fallbackRadius : topRight,
      bottomLeft: requestedRadius?.bottomLeft == Radius.zero
          ? (topLeft == Radius.zero ? fallbackRadius : topLeft)
          : requestedRadius?.bottomLeft ?? fallbackRadius,
      bottomRight: requestedRadius?.bottomRight == Radius.zero
          ? (topRight == Radius.zero ? fallbackRadius : topRight)
          : requestedRadius?.bottomRight ?? fallbackRadius,
    );

    return Padding(
      padding: const EdgeInsets.all(8),
      child: RepaintBoundary(
        child: GlassSurface(
          preset: GlassSurfacePreset.sheet,
          fillColor: AppGlassTokens.sheetFillFor(context),
          blurSigma: 10,
          borderRadius: borderRadius,
          edgeIntensity: 0.48,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class GlassActionTile extends StatelessWidget {
  const GlassActionTile({
    super.key,
    required this.icon,
    this.color = FeatureIcon.blue,
    required this.title,
    this.value,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppEntityTokens.fillFor(context),
      borderRadius: BorderRadius.circular(AppRadii.card),
      clipBehavior: Clip.antiAlias,
      child: HyperPress(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              FeatureIcon(icon, color: color, size: 38),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: theme.textTheme.bodyLarge)),
              if (value != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    value!,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppPalette.textSecondaryFor(context),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              HyperIcon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
