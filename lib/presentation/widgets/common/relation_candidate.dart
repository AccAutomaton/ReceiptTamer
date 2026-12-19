import 'package:material_ui/material_ui.dart';

import '../../../core/utils/date_formatter.dart';
import '../../hyper/hyper_icon.dart';
import 'app_card.dart';

/// Shows the full number even when several receipts share a name and a date.
class RelationCandidate extends StatelessWidget {
  const RelationCandidate({
    super.key,
    required this.leading,
    required this.title,
    required this.date,
    required this.number,
    required this.amount,
    required this.onTap,
    this.selected = false,
    this.showChevron = true,
    this.selectionColor,
    this.status,
    this.action,
  });

  final Widget leading;
  final String title;
  final String date;
  final String number;
  final double amount;
  final VoidCallback? onTap;
  final bool selected;
  final bool showChevron;
  final Color? selectionColor;
  final Widget? status;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = selectionColor ?? colors.primary;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final name = Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    final value = Text(
      DateFormatter.formatAmount(amount),
      style: theme.textTheme.titleMedium?.copyWith(
        color: selected ? accent : colors.onSurface,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return AppCard(
      onTap: onTap,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 14, 14, 14),
      backgroundColor: selected ? accent.withValues(alpha: .07) : null,
      borderSide: selected
          ? BorderSide(color: accent.withValues(alpha: .35))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 48, child: Center(child: leading)),
              const SizedBox(width: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final stacked = bounds.maxWidth < 234 * scale;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (stacked) ...[
                          name,
                          const SizedBox(height: 4),
                          value,
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: name),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: bounds.maxWidth * .46,
                                ),
                                child: value,
                              ),
                            ],
                          ),
                        const SizedBox(height: 4),
                        Text(date, style: caption),
                        if (number.isNotEmpty) Text(number, style: caption),
                      ],
                    );
                  },
                ),
              ),
              if (showChevron && onTap != null) ...[
                const SizedBox(width: 6),
                HyperIcon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ],
          ),
          if (status != null || action != null)
            Padding(
              padding: EdgeInsets.only(
                top: action == null ? 4 : 10,
                left: scale > 1.35 ? 8 : 54,
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [?status, ?action],
              ),
            ),
        ],
      ),
    );
  }
}
