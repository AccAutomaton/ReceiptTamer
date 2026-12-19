import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/presentation/widgets/common/relation_candidate.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

/// Invoice selector card widget for displaying invoice info
/// Used in the InvoiceSelectorScreen for selecting an invoice to link with an order
class InvoiceSelectorCard extends StatelessWidget {
  final Invoice invoice;
  final int orderCount;
  final bool isCurrent;
  final VoidCallback? onTap;

  const InvoiceSelectorCard({
    super.key,
    required this.invoice,
    required this.orderCount,
    this.isCurrent = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final invoiceDate =
        invoice.invoiceDate != null && invoice.invoiceDate!.isNotEmpty
        ? DateTime.tryParse(invoice.invoiceDate!)
        : null;
    final formattedDate = invoiceDate != null
        ? DateFormatter.formatDisplay(invoiceDate)
        : '-';

    return RelationCandidate(
      selected: isCurrent,
      leading: const LedgerGlyph(LedgerMark.invoice),
      title: invoice.sellerName.isEmpty ? '未填写销售方' : invoice.sellerName,
      date: formattedDate,
      number: invoice.invoiceNumber,
      amount: invoice.totalAmount,
      onTap: onTap,
      status: Text(
        isCurrent
            ? '当前关联 · 共 $orderCount 笔'
            : orderCount == 0
            ? '未关联订单'
            : '已关联 $orderCount 笔',
        style: theme.textTheme.bodySmall?.copyWith(
          color: orderCount > 0
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
