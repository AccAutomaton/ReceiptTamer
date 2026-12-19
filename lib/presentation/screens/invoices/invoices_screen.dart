import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_filters.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_list.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_ledger_row.dart';

typedef _InvoiceRow = ({Invoice invoice, int count});

class InvoicesScreen extends ConsumerWidget {
  const InvoicesScreen({super.key, this.filterOrderId});
  final int? filterOrderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(invoiceRepositoryProvider);
    final id = filterOrderId;
    final shop = id == null
        ? null
        : ref.watch(orderByIdProvider(id)).value?.shopName.trim();
    return LedgerList<_InvoiceRow>(
      key: ValueKey(id),
      source: repository,
      invoice: true,
      scoped: id != null,
      title: shop == null || shop.isEmpty ? '发票列表' : '$shop 的发票',
      onAdd: () => context.push(
        id == null ? '/invoices/new' : '/invoices/new?orderId=$id',
      ),
      load: (filter) async {
        final rows = await switch (filter.kind) {
          LedgerFilterKind.all =>
            id == null ? repository.getAll() : repository.getByOrderId(id),
          LedgerFilterKind.today => repository.getTodayInvoices(),
          LedgerFilterKind.currentMonth => repository.getThisMonthInvoices(),
          LedgerFilterKind.months => repository.search(
            startDate: filter.months!.startDate,
            endDate: filter.months!.endDate,
          ),
          LedgerFilterKind.search => repository.search(keyword: filter.keyword),
          LedgerFilterKind.linked => repository.search(hasLinkedOrder: true),
          LedgerFilterKind.unlinked => repository.getWithoutOrders(),
        };
        final ids = rows.map((item) => item.id).whereType<int>().toList();
        final counts = ids.isEmpty
            ? const <int, int>{}
            : await repository.getOrderCountsForInvoices(ids);
        return [
          for (final invoice in rows)
            (invoice: invoice, count: counts[invoice.id] ?? 0),
        ];
      },
      date: (item) => DateFormatter.resolveLedgerDate(
        businessDate: item.invoice.invoiceDate,
        createdAt: item.invoice.createdAt,
      ),
      amount: (item) => item.invoice.totalAmount,
      linked: (item) => item.count > 0,
      row: (context, item) => InvoiceLedgerRow(
        key: ValueKey('invoice-ledger-row-${item.invoice.id}'),
        invoice: item.invoice,
        orderCount: item.count,
        onTap: (item.invoice.id ?? 0) > 0
            ? () => context.push('/invoices/${item.invoice.id}')
            : null,
      ),
    );
  }
}
