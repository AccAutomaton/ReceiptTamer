import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';

/// The checkmark and text toggle selection. The chevron opens detail independently.
class ReceiptSelectionRow extends StatelessWidget {
  const ReceiptSelectionRow({
    super.key,
    required this.name,
    required this.number,
    this.date = '',
    required this.amount,
    required this.detailsLabel,
    required this.selected,
    required this.onSelect,
    required this.onDetails,
    this.relation,
  });

  final String name, number, date, detailsLabel;
  final String? relation;
  final double amount;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final money = DateFormatter.formatAmount(amount);
    return ColoredBox(
      color: selected
          ? AppPalette.selectedFillFor(context)
          : Colors.transparent,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              checked: selected,
              enabled: onSelect != null,
              onTap: onSelect,
              excludeSemantics: true,
              label: [
                name,
                money,
                if (date.isNotEmpty) date,
                if (number.isNotEmpty) number,
                ?relation,
              ].join('，'),
              child: HyperPress(
                onTap: onSelect,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      HyperCheck(
                        value: selected,
                        onChanged: onSelect == null ? null : (_) => onSelect!(),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            LayoutBuilder(
                              builder: (context, bounds) {
                                final title = Text(
                                  name,
                                  style: theme.textTheme.titleSmall,
                                );
                                final amountLabel = FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    money,
                                    style: AppTypography.amount(
                                      context,
                                      fontSize: 16,
                                    ),
                                  ),
                                );
                                if (bounds.maxWidth /
                                        AppTypography.accessibilityScaleOf(
                                          context,
                                        ) <
                                    208) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      title,
                                      const SizedBox(height: 4),
                                      amountLabel,
                                    ],
                                  );
                                }
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: title),
                                    const SizedBox(width: 10),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: bounds.maxWidth * 0.42,
                                      ),
                                      child: amountLabel,
                                    ),
                                  ],
                                );
                              },
                            ),
                            if (date.isNotEmpty ||
                                relation != null ||
                                number.isNotEmpty)
                              const SizedBox(height: 5),
                            if (date.isNotEmpty || relation != null)
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                spacing: 10,
                                runSpacing: 3,
                                children: [
                                  Text(date, style: secondary),
                                  if (relation != null)
                                    Text(relation!, style: secondary),
                                ],
                              ),
                            if (number.isNotEmpty)
                              Text(
                                number,
                                style: secondary?.copyWith(
                                  fontFeatures: AppTypography.tabularFigures,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          HyperIconAction(
            tooltip: detailsLabel,
            onPressed: onDetails,
            icon: HyperIcon(
              Icons.chevron_right_rounded,
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}
