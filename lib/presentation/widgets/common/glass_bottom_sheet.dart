import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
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
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.34),
    builder: (context) => SafeArea(top: false, child: builder(context)),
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
    useSafeArea: true,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.34),
    shape: shape,
    builder: (sheetContext) {
      final content = SafeArea(
        top: false,
        child: GlassBottomSheet(shape: shape, child: builder(sheetContext)),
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

/// Scrollable, independently focusable alternatives to a floating dropdown.
Future<int?> showGlassChoiceSheet({
  required BuildContext context,
  required List<String> labels,
  required int selected,
  String? title,
  Widget? Function(int)? leadingBuilder,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassContentBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(title, style: Theme.of(sheet).textTheme.titleLarge),
            ),
          for (var i = 0; i < labels.length; i++)
            Semantics(
              container: true,
              excludeSemantics: true,
              button: true,
              label: labels[i],
              selected: selected == i,
              onTap: () => Navigator.pop(sheet, i),
              child: HyperPreference(
                title: Text(labels[i]),
                leading: leadingBuilder?.call(i),
                trailing: i == selected
                    ? const HyperIcon(Icons.check_rounded)
                    : null,
                selected: selected == i,
                onTap: () => Navigator.pop(sheet, i),
              ),
            ),
        ],
      ),
    ),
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(top: 9, bottom: 3),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: .18),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: const SizedBox(width: 38, height: 4),
                  ),
                ),
              ),
              Flexible(
                child: Padding(padding: padding, child: child),
              ),
            ],
          ),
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
    this.keepValueTogether = false,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? value;
  final bool keepValueTogether;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Text(
      title,
      style: const TextStyle(fontWeight: FontWeight.w500),
    );
    final detail = value == null
        ? null
        : Text(
            value!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
    return HyperPreference(
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      leading: FeatureIcon(icon, color: color, size: 38),
      trailing: const HyperIcon(Icons.chevron_right_rounded, size: 17),
      onTap: onTap,
      // Keep a short label and value together if there is space for both.
      title: detail == null
          ? label
          : SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  label,
                  if (keepValueTogether)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: detail,
                    )
                  else
                    detail,
                ],
              ),
            ),
    );
  }
}
