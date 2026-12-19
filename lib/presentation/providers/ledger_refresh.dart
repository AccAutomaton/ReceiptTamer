import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'invoice_provider.dart' as bills;
import 'ledger_data_revision_provider.dart';
import 'order_provider.dart' as orders;

/// A failed reload is recoverable. The write has already committed.
Future<bool> refreshLedgerProviders(
  ProviderContainer container, {
  bool keepInvoiceFilter = true,
}) async {
  try {
    container.read(ledgerDataRevisionProvider.notifier).markChanged();
    final filter = keepInvoiceFilter
        ? container.read(bills.invoiceProvider).filterOrderId
        : null;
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
    return container.read(orders.orderProvider).errorMessage == null &&
        container.read(bills.invoiceProvider).errorMessage == null;
  } catch (_) {
    return false;
  }
}
