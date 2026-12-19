import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

class InvoiceRelationTransferItem {
  const InvoiceRelationTransferItem({
    required this.order,
    required this.sourceInvoices,
  });

  final Order order;
  final List<Invoice> sourceInvoices;
}

String invoiceRelationLabel(Invoice invoice) {
  final number = invoice.invoiceNumber.trim();
  if (number.isNotEmpty) return '发票 $number';

  final seller = invoice.sellerName.trim();
  if (seller.isNotEmpty) return seller;

  return invoice.id == null ? '原发票' : '发票 #${invoice.id}';
}

Future<bool> showInvoiceRelationTransferDialog({
  required BuildContext context,
  required List<InvoiceRelationTransferItem> items,
  required String targetLabel,
}) async {
  if (items.isEmpty) return true;

  final totalAmount = items.fold<double>(
    0,
    (sum, item) => sum + item.order.amount,
  );
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => GlassAlertDialog(
      title: const Text('确认转移关联'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (items.length > 1) ...[
            Text(
              '${items.length} 笔订单 · 合计 ${DateFormatter.formatAmount(totalAmount)}',
            ),
            const SizedBox(height: 14),
          ],
          for (final item in items) ...[
            _TransferLine(item: item, targetLabel: targetLabel),
            if (item != items.last) const HyperDivider(height: 20),
          ],
        ],
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('保留原关联'),
        ),
        HyperAction(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('确认转移'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class _TransferLine extends StatelessWidget {
  const _TransferLine({required this.item, required this.targetLabel});

  final InvoiceRelationTransferItem item;
  final String targetLabel;

  @override
  Widget build(BuildContext context) {
    final sourceLabel = item.sourceInvoices.isEmpty
        ? '原发票'
        : item.sourceInvoices.map(invoiceRelationLabel).join('、');
    final orderLabel = item.order.shopName.trim().isEmpty
        ? '未命名订单'
        : item.order.shopName.trim();

    final theme = Theme.of(context);
    final details = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final order = item.order;
    final date = DateTime.tryParse(order.orderDate ?? '');
    final day = date != null
        ? DateFormatter.formatDisplay(date)
        : order.orderDate ?? '';
    final meal = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(order.mealTime),
    );
    final code = order.orderNumber.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(orderLabel, style: theme.textTheme.titleMedium),
            Text(
              DateFormatter.formatAmount(order.amount),
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text('$day $meal'.trim(), style: details),
        if (code.isNotEmpty) Text(code, style: details),
        const SizedBox(height: 16),
        Text('原关联', style: details),
        Text(sourceLabel, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 10),
        Text('转移至', style: details),
        Text(
          targetLabel,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
