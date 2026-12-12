import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/invoice_provider.dart' as bills;
import '../../providers/ledger_data_revision_provider.dart';
import '../../providers/order_provider.dart' as orders;
import '../../widgets/common/app_notice.dart';

/// Refresh is separate from the transaction. A failed repaint must not re-run
/// a receipt or make an already committed action look safe to resubmit.
Future<void> refreshLedger(
  BuildContext context, {
  ProviderContainer? owner,
}) async {
  try {
    final container =
        owner ?? ProviderScope.containerOf(context, listen: false);
    container.read(ledgerDataRevisionProvider.notifier).markChanged();
    final filter = container.read(bills.invoiceProvider).filterOrderId;
    container.invalidate(orders.orderCountProvider);
    container.invalidate(orders.todayOrderCountProvider);
    container.invalidate(orders.totalOrderAmountProvider);
    container.invalidate(orders.orderByIdProvider);
    container.invalidate(bills.invoiceCountProvider);
    container.invalidate(bills.todayInvoiceCountProvider);
    container.invalidate(bills.totalInvoiceAmountProvider);
    container.invalidate(bills.invoiceByIdProvider);
    container.invalidate(bills.invoicesByOrderIdProvider);
    container.invalidate(bills.invoiceCountByOrderIdProvider);
    await Future.wait([
      container.read(orders.orderProvider.notifier).loadOrders(refresh: true),
      container
          .read(bills.invoiceProvider.notifier)
          .loadInvoices(refresh: true, filterOrderId: filter),
    ]);
  } catch (_) {
    if (context.mounted) AppNotice.warning(context, '账本已更新，请下拉刷新列表。');
  }
}
