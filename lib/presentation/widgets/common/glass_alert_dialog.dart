import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

export 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart'
    show showGlassContentBottomSheet;

class GlassAlertDialog extends StatelessWidget {
  const GlassAlertDialog({
    super.key,
    this.title,
    this.titlePadding,
    this.content,
    this.contentPadding,
    this.actions,
    this.actionsPadding,
    this.insetPadding,
    this.shape,
    this.maxWidth = 500,
    this.scrollable = false,
  });

  final Widget? title;
  final EdgeInsetsGeometry? titlePadding;
  final Widget? content;
  final EdgeInsetsGeometry? contentPadding;
  final List<Widget>? actions;
  final EdgeInsetsGeometry? actionsPadding;
  final EdgeInsets? insetPadding;
  final ShapeBorder? shape;
  final double maxWidth;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final radius = _borderRadiusFromShape() ?? BorderRadius.circular(32);
    final shortScreen = media.size.height - media.viewInsets.vertical < 440;
    final centered =
        media.size.shortestSide >= 600 ||
        media.orientation == Orientation.landscape;
    final caption = title == null
        ? null
        : Padding(
            padding:
                titlePadding ??
                EdgeInsets.fromLTRB(22, shortScreen ? 12 : 22, 22, 0),
            child: DefaultTextStyle.merge(
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w500,
              ),
              child: Semantics(header: true, child: title!),
            ),
          );
    final body = content == null
        ? null
        : Padding(
            key: const ValueKey('dialog-content'),
            padding:
                contentPadding ??
                (shortScreen
                    ? EdgeInsets.fromLTRB(22, title == null ? 12 : 8, 22, 4)
                    : EdgeInsets.fromLTRB(22, title == null ? 20 : 14, 22, 12)),
            child: DefaultTextStyle.merge(
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface,
                height: 1.46,
              ),
              child: content!,
            ),
          );
    final commands = actions;
    final footer = commands == null || commands.isEmpty
        ? null
        : Padding(
            padding:
                actionsPadding ??
                (shortScreen
                    ? const EdgeInsets.fromLTRB(16, 6, 16, 10)
                    : const EdgeInsets.fromLTRB(16, 10, 16, 16)),
            child: HyperDialogActions(
              child: _DialogButtons(children: commands),
            ),
          );
    return Dialog(
      alignment: centered ? Alignment.center : Alignment.bottomCenter,
      backgroundColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      insetPadding:
          insetPadding ??
          EdgeInsets.symmetric(
            horizontal: centered ? 24 : 12,
            vertical: shortScreen ? 6 : 12,
          ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: RepaintBoundary(
          child: GlassSurface(
            borderRadius: radius,
            fillColor: AppGlassTokens.sheetFillFor(context),
            blurSigma: 12,
            preset: GlassSurfacePreset.dialog,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(16);
                final short = constraints.maxHeight < scale * 9 + 116;
                // The keyboard can cross the short-height threshold while
                // opening. Keep the input in the same scrollable so the
                // editable element, focus and composing range all survive.
                final scrollTitle = short || scrollable;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!scrollTitle && caption != null) caption,
                    Flexible(
                      key: const ValueKey('dialog-viewport'),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (scrollTitle && caption != null) caption,
                            ?body,
                            if (short && footer != null) footer,
                          ],
                        ),
                      ),
                    ),
                    if (!short && footer != null) footer,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  BorderRadius? _borderRadiusFromShape() {
    final dialogShape = shape;
    if (dialogShape is RoundedRectangleBorder) {
      final radius = dialogShape.borderRadius;
      if (radius is BorderRadius) return radius;
    }
    return null;
  }
}

class _DialogButtons extends StatelessWidget {
  const _DialogButtons({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.textScalerOf(context).scale(16);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Short text actions such as 清除 / 取消 / 确定 can share one
        // row after the keyboard closes. Keep longer actions scrollable.
        final shortRow =
            (children.length == 2 ||
                (MediaQuery.sizeOf(context).height < 440 &&
                    children.length <= 3)) &&
            children.every((item) {
              if (item is! HyperAction ||
                  item.icon != null ||
                  item.child is! Text) {
                return false;
              }
              final label = (item.child as Text).data;
              if (label == null) return false;
              final slot =
                  (constraints.maxWidth - 10 * (children.length - 1)) /
                  children.length;
              return size * label.runes.length + 40 <= slot;
            });
        final stacked =
            !shortRow &&
            (children.length > 2 || size * 5 + 36 > constraints.maxWidth / 2);
        if (stacked) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                children[i],
              ],
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: children[i]),
            ],
          ],
        );
      },
    );
  }
}
