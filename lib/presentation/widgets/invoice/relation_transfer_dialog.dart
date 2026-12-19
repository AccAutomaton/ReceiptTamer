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
  Invoice? targetInvoice,
  List<Order> removed = const [],
  int retained = 0,
}) async {
  if (items.isEmpty && removed.isEmpty) return false;
  final transfer =
      targetInvoice == null ||
      items.any((item) => item.sourceInvoices.isNotEmpty);
  final unlink = items.isEmpty;
  final title = unlink
      ? '解除订单关联？'
      : transfer
      ? '确认转移关联'
      : removed.isNotEmpty
      ? '调整关联订单？'
      : '关联订单与发票？';
  final confirm = unlink
      ? '解除关联'
      : transfer
      ? '确认转移'
      : removed.isNotEmpty
      ? '保存关联'
      : '确认关联';
  final totalAmount = items.fold<double>(
    0,
    (sum, item) => sum + item.order.amount,
  );
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      );
      return GlassAlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (targetInvoice != null) ...[
              if (transfer) Text('转移至', style: muted),
              _InvoiceSummary(invoice: targetInvoice),
              if (retained > 0) Text('保留已关联的 $retained 笔订单', style: muted),
              const HyperDivider(height: 24),
            ],
            if (items.length > 1 || removed.isNotEmpty && items.isNotEmpty)
              Text(
                '新增 ${items.length} 笔 · 实付 ${DateFormatter.formatAmount(totalAmount)}',
                style: muted,
              ),
            for (final item in items) ...[
              _OrderSummary(order: item.order),
              if (item.sourceInvoices.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('原关联', style: muted),
                for (final source in item.sourceInvoices)
                  _InvoiceSummary(invoice: source),
              ],
              if (item != items.last || removed.isNotEmpty)
                const HyperDivider(height: 20),
            ],
            if (removed.isNotEmpty) ...[
              Text('解除 ${removed.length} 笔关联，订单仍会保留', style: muted),
              for (final order in removed) ...[
                _OrderSummary(order: order),
                if (order != removed.last) const HyperDivider(height: 20),
              ],
            ],
            if (targetInvoice == null) ...[
              const SizedBox(height: 10),
              Text('转移至', style: muted),
              Text(
                targetLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context, false),
            child: Text(transfer ? '保留原关联' : '取消'),
          ),
          HyperAction(
            backgroundColor: unlink ? theme.colorScheme.error : null,
            foregroundColor: unlink ? theme.colorScheme.onError : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirm),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

class _InvoiceSummary extends StatelessWidget {
  const _InvoiceSummary({required this.invoice});
  final Invoice invoice;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(invoice.invoiceDate ?? '');
    final name = invoice.sellerName.trim();
    final number = invoice.invoiceNumber.trim();
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              name.isNotEmpty ? name : '未填写销售方',
              style: theme.textTheme.titleMedium,
            ),
            Text(
              DateFormatter.formatAmount(invoice.totalAmount),
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        if (date != null)
          Text('开票 ${DateFormatter.formatDisplay(date)}', style: style),
        if (number.isNotEmpty || name.isEmpty)
          Text(invoiceRelationLabel(invoice), style: style),
      ],
    );
  }
}

class _OrderSummary extends StatelessWidget {
  const _OrderSummary({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final orderLabel = order.shopName.trim().isEmpty
        ? '未命名订单'
        : order.shopName.trim();
    final theme = Theme.of(context);
    final details = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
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
      ],
    );
  }
}
