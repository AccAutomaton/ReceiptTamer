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
        ),
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.row, this.summary});
  final MealDetailsSheet? summary;
  final DailyMealDetails row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    Widget field(
      String content, {
      bool start = false,
      bool total = false,
      bool label = false,
    }) {
      return Expanded(
        flex: start ? 2 : 3,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: start ? Alignment.centerLeft : Alignment.centerRight,
          child: Text(
            content,
            style: label
                ? small
                : theme.textTheme.bodyMedium?.copyWith(
                    fontFeatures: AppTypography.tabularFigures,
                    fontWeight: total ? FontWeight.w600 : FontWeight.w400,
                    color: total ? colors.primary : colors.onSurface,
                  ),
          ),
        ),
      );
    }

    Widget amounts(
      String title,
      double paid,
      double invoice, {
      bool total = false,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            field(title, start: true, total: total),
            field(paid.toStringAsFixed(2), total: total),
            field(invoice.toStringAsFixed(2), total: total),
          ],
        ),
      );
    }

    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.dateDisplay, style: theme.textTheme.titleMedium),
          const SizedBox(height: 10),
          Row(
            children: [
              field('餐次', start: true, label: true),
              field('实付', label: true),
              field('发票', label: true),
            ],
          ),
          const SizedBox(height: 3),
          amounts('早餐', row.breakfastPaid, row.breakfastInvoice),
          amounts('午餐', row.lunchPaid, row.lunchInvoice),
          amounts('晚餐', row.dinnerPaid, row.dinnerInvoice),
          const HyperDivider(height: 10),
          amounts(
            '合计',
            summary?.totalPaid ?? row.totalPaid,
            summary?.totalInvoice ?? row.totalInvoice,
            total: true,
          ),
        ],
      ),
    );
  }
}
