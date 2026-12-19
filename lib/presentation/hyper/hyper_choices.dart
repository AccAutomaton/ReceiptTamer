import 'dart:math' as math;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import 'hyper_action.dart';
import 'hyper_icon.dart';
import 'hyper_press.dart';

/// Native segmented control, with a wrapping layout when fixed tab padding
/// would truncate a choice. Optional groups may also clear their selection.
class HyperSegments<T extends Object> extends StatelessWidget {
  const HyperSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.onClear,
    this.compact = false,
  }) : assert(options.length > 0);
  final Map<T, String> options;
  final T? selected;
  final ValueChanged<T>? onChanged;
  final VoidCallback? onClear;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final values = options.keys.toList(growable: false);
    final labels = options.values.toList(growable: false);
    final index = values.indexWhere((value) => value == selected);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mi = MiuixTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final style = mi.textStyles.body2.copyWith(
      fontSize: 14,
      height: 1.27,
      fontWeight: FontWeight.w500,
      fontFamily: AppTypography.bodyFamily,
    );
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    );
    var maxLabel = 0.0;
    for (final label in labels) {
      painter.text = TextSpan(text: label, style: style);
      painter.layout();
      maxLabel = math.max(maxLabel, painter.width);
    }
    painter.dispose();
    final track = theme.brightness == Brightness.dark
        ? const Color(0xFF26262B)
        : const Color(0xFFECECF1);
    final thumb = theme.brightness == Brightness.dark
        ? const Color(0xFF48484F)
        : Colors.white;
    void select(int i) {
      if (i == index) {
        onClear?.call();
      } else {
        onChanged?.call(values[i]);
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final preferred = (maxLabel.ceilToDouble() + 38) * labels.length + 8;
        final width = !constraints.hasBoundedWidth || compact
            ? math.min(preferred, constraints.maxWidth)
            : constraints.maxWidth;
        final disableMotion = MediaQuery.disableAnimationsOf(context);
        final canUseRow =
            onClear == null &&
            index >= 0 &&
            width >= preferred &&
            !disableMotion &&
            scaler.scale(14) < 25;
        if (canUseRow) {
          return SizedBox(
            width: width,
            child: MiuixTheme(
              data: mi.copyWith(
                textStyles: mi.textStyles.copy(
                  subtitle: style,
                  body2: style.copyWith(fontWeight: FontWeight.w400),
                ),
              ),
              child: MiuixGlassSegmentedTabRow(
                tabs: labels,
                selectedIndex: index,
                onSelect: onChanged == null ? null : select,
                height: 50,
                surfaceAlpha: .36,
                indicatorColor: thumb,
                trackColor: track,
                shadow: null,
                showStroke: false,
                selectedContentColor: scheme.primary,
                contentColor: scheme.onSurface,
              ),
            ),
          );
        }
        final available = math.max(0.0, width - 8);
        var columns = labels.length;
        if (available / columns < maxLabel + 8) {
          columns = labels.length == 4 && available / 2 >= maxLabel + 8 ? 2 : 1;
        }
        final item = available / columns;
        return SizedBox(
          width: width,
          child: MiuixCard(
            cornerRadius: 24,
            colors: MiuixCardColors(
              color: track,
              contentColor: scheme.onSurface,
            ),
            insideMargin: const EdgeInsets.all(4),
            child: Wrap(
              children: [
                for (int i = 0; i < labels.length; i++)
                  Semantics(
                    selected: i == index,
                    inMutuallyExclusiveGroup: true,
                    child: HyperPress(
                      borderRadius: BorderRadius.circular(20),
                      onTap: onChanged == null ? null : () => select(i),
                      child: AnimatedContainer(
                        duration: disableMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        width: item,
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          shape: const MiuixSquircleBorder(cornerRadius: 20),
                          color: i == index ? thumb : Colors.transparent,
                        ),
                        child: Text(
                          labels[i],
                          textAlign: TextAlign.center,
                          style: style.copyWith(
                            color: i == index
                                ? scheme.primary
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class HyperDateTag extends StatelessWidget {
  const HyperDateTag({
    super.key,
    required this.label,
    required this.onDeleted,
    this.deleteButtonTooltipMessage = '清除日期筛选',
  });

  final Widget label;
  final VoidCallback? onDeleted;
  final String deleteButtonTooltipMessage;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MiuixCard(
      cornerRadius: 24,
      colors: MiuixCardColors(
        color: AppEntityTokens.subtleFillFor(context),
        contentColor: scheme.primary,
      ),
      insideMargin: const EdgeInsetsDirectional.only(start: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HyperIcon(Icons.calendar_month, size: 18, color: scheme.primary),
          const SizedBox(width: 7),
          Flexible(
            child: DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodyMedium,
              child: label,
            ),
          ),
          HyperIconAction(
            icon: const HyperIcon(Icons.close_rounded, size: 17),
            tooltip: deleteButtonTooltipMessage,
            onPressed: onDeleted,
          ),
        ],
      ),
    );
  }
}
