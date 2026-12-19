import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/relation_candidate.dart';

/// Order selector card widget for displaying order info with checkbox
/// Used in the OrderSelectorScreen for selecting orders to link with invoices
class OrderSelectorCard extends StatelessWidget {
  final Order order;
  final bool isSelected;
  final VoidCallback? onTap;
  final ValueChanged<bool?>? onCheckChanged;
  final bool showInvoiceStatus;
  final String? linkedInvoiceLabel;
  final VoidCallback? onTransfer;
  final bool transferApproved;

  const OrderSelectorCard({
    super.key,
    required this.order,
    required this.isSelected,
    this.onTap,
    this.onCheckChanged,
    this.showInvoiceStatus = true,
    this.linkedInvoiceLabel,
    this.onTransfer,
    this.transferApproved = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final orderDate = order.orderDate != null && order.orderDate!.isNotEmpty
        ? DateTime.tryParse(order.orderDate!)
        : null;
    final mealTime = DateFormatter.mealTimeFromString(order.mealTime);
    final formattedDate = orderDate != null
        ? DateFormatter.formatDisplay(orderDate)
        : order.orderDate ?? '-';
    final formattedMealTime = DateFormatter.mealTimeToDisplayName(mealTime);

    final transferRequired = onTransfer != null;
    final linked = linkedInvoiceLabel ?? '其他发票';
    return RelationCandidate(
      selected: isSelected,
      leading: Semantics(
        label: transferRequired && !isSelected ? '需要转移关联' : '选择订单',
        child: HyperCheck(value: isSelected, onChanged: onCheckChanged),
      ),
      title: order.shopName.isEmpty ? '未命名店铺' : order.shopName,
      date: '$formattedDate $formattedMealTime',
      number: order.orderNumber,
      amount: order.amount,
      onTap: onTap,
      status: transferApproved
          ? Text(
              '待转移 · $linked',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
              ),
            )
          : transferRequired
          ? Text(
              '当前关联：$linked',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            )
          : showInvoiceStatus && order.hasInvoice
          ? Text(
              '已关联发票',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
              ),
            )
          : null,
      action: transferRequired
          ? Semantics(
              button: true,
              label: '将此订单从${linkedInvoiceLabel ?? '原发票'}转移到目标发票',
              child: HyperAction(
                tone: HyperTone.secondary,
                onPressed: onTransfer,
                child: const Text('转移关联'),
              ),
            )
          : null,
    );
  }
}
