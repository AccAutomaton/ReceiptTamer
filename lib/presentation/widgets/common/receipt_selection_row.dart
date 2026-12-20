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
    this.compact = false,
  });

  final String name, number, date, detailsLabel;
  final String? relation;
  final double amount;
  final bool selected;
  final bool compact;
  final VoidCallback? onSelect;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final money = DateFormatter.formatAmount(amount);
    final title = Text(name, style: theme.textTheme.titleSmall);
    final price = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(money, style: AppTypography.amount(context, fontSize: 16)),
    );
    final check = HyperCheck(
      value: selected,
      onChanged: onSelect == null ? null : (_) => onSelect!(),
    );
    final details = HyperIconAction(
      tooltip: detailsLabel,
      onPressed: onDetails,
      icon: HyperIcon(
        Icons.chevron_right_rounded,
        color: theme.colorScheme.outline,
      ),
    );
    final metadata = <Widget>[
      if (date.isNotEmpty || relation != null || number.isNotEmpty)
        const SizedBox(height: 5),
      if (date.isNotEmpty || relation != null)
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          runSpacing: 3,
          children: [
            Text(date, style: secondary),
            if (relation != null) Text(relation!, style: secondary),
          ],
        ),
      if (number.isNotEmpty)
        Text(
          number,
          style: secondary?.copyWith(
            fontFeatures: AppTypography.tabularFigures,
          ),
        ),
    ];

    Widget choice(Widget child) => Semantics(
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
      child: HyperPress(onTap: onSelect, child: child),
    );

    final color = selected
        ? AppPalette.selectedFillFor(context)
        : Colors.transparent;
    if (compact) {
      // 长商户名不应把勾选和详情入口推到横屏视口下方。
      return ColoredBox(
        color: color,
        child: Stack(
          children: [
            choice(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      check,
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: price,
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [title, ...metadata],
                    ),
                  ),
                ],
              ),
            ),
            PositionedDirectional(top: 0, end: 0, child: details),
          ],
        ),
      );
    }
    return ColoredBox(
      color: color,
      child: Row(
        children: [
          Expanded(
            child: choice(
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    check,
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(
                            builder: (context, bounds) {
                              if (bounds.maxWidth /
                                      AppTypography.accessibilityScaleOf(
                                        context,
                                      ) <
                                  208) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    title,
                                    const SizedBox(height: 4),
                                    price,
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
                                    child: price,
                                  ),
                                ],
                              );
                            },
                          ),
                          ...metadata,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          details,
        ],
      ),
    );
  }
}
