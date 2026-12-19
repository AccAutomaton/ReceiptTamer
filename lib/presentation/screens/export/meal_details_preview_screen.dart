import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../data/models/daily_meal_details.dart';
import '../../../data/services/meal_details_export_service.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_bar.dart';
import '../../hyper/hyper_divider.dart';
import '../../hyper/hyper_icon.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/glass_page_scaffold.dart';

/// 用本次写出工作簿的行按天展示，不回查可能已经变动的账本。
class MealDetailsPreviewScreen extends StatelessWidget {
  const MealDetailsPreviewScreen({
    super.key,
    required this.sheet,
    required this.onShare,
    this.onOpen,
  });

  final MealDetailsSheet sheet;
  final VoidCallback onShare;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    // Use the same columns for every day, including the totals card.
    final digits = [
      sheet.totalPaid,
      sheet.totalInvoice,
    ].map((n) => n.toStringAsFixed(2).length).reduce((a, b) => a > b ? a : b);
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('用餐明细'),
        actions: [
          if (onOpen case final open?)
            HyperIconAction(
              tooltip: '用其他应用打开',
              icon: const HyperIcon(Icons.open_in_new),
              onPressed: open,
            ),
          HyperIconAction(
            tooltip: '分享表格',
            icon: const HyperIcon(Icons.share),
            onPressed: onShare,
          ),
        ],
      ),
      body: ListView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.paddingOf(context).bottom + 12,
        ),
        itemCount: sheet.rows.length + 1,
        itemBuilder: (context, index) => _DayCard(
          row: index == 0 ? sheet.totals : sheet.rows[index - 1],
          summary: index == 0 ? sheet : null,
          digits: digits,
        ),
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.row, required this.digits, this.summary});
  final int digits;
  final MealDetailsSheet? summary;
  final DailyMealDetails row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    final values = [
      ('早餐', row.breakfastPaid, row.breakfastInvoice),
      ('午餐', row.lunchPaid, row.lunchInvoice),
      ('晚餐', row.dinnerPaid, row.dinnerInvoice),
      (
        '合计',
        summary?.totalPaid ?? row.totalPaid,
        summary?.totalInvoice ?? row.totalInvoice,
      ),
    ];
    final regular = theme.textTheme.bodyMedium!.copyWith(
      fontFeatures: AppTypography.tabularFigures,
    );
    final highlight = regular.copyWith(
      fontWeight: FontWeight.w600,
      color: colors.primary,
    );
    Widget number(double value, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(value.toStringAsFixed(2), style: style),
    );

    Widget pair(String label, double amount, TextStyle style) => Row(
      children: [
        Text(label, style: small),
        const SizedBox(width: 10),
        Expanded(child: number(amount, style)),
      ],
    );

    Widget amounts((String, double, double) meal, {required bool stacked}) {
      final (title, paid, invoice) = meal;
      final style = title == '合计' ? highlight : regular;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: stacked ? 8 : 5),
        child: Row(
          children: [
            SizedBox(
              width:
                  MediaQuery.textScalerOf(context).scale(regular.fontSize!) *
                  2.6,
              child: Text(title, style: style),
            ),
            if (stacked)
              Expanded(
                child: Column(
                  children: [
                    pair('实付', paid, style),
                    const SizedBox(height: 4),
                    pair('发票', invoice, style),
                  ],
                ),
              )
            else ...[
              Expanded(child: number(paid, style)),
              const SizedBox(width: 10),
              Expanded(child: number(invoice, style)),
            ],
          ],
        ),
      );
    }

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final unit = MediaQuery.textScalerOf(
            context,
          ).scale(regular.fontSize!);
          final stacked = box.maxWidth < unit * (2.6 + digits * 1.16) + 16;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.dateDisplay, style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              if (!stacked)
                Row(
                  children: [
                    SizedBox(
                      width: unit * 2.6,
                      child: Text('餐次', style: small),
                    ),
                    Expanded(
                      child: Text('实付', textAlign: TextAlign.end, style: small),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('发票', textAlign: TextAlign.end, style: small),
                    ),
                  ],
                ),
              for (final meal in values.take(3))
                amounts(meal, stacked: stacked),
              const HyperDivider(height: 10),
              amounts(values.last, stacked: stacked),
            ],
          );
        },
      ),
    );
  }
}
