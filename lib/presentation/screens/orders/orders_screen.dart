import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_filters.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_list.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_ledger_row.dart';

class OrdersScreen extends ConsumerWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(orderRepositoryProvider);
    return LedgerList<Order>(
      source: repository,
      invoice: false,
      title: '订单列表',
      onAdd: () => context.push('/orders/new'),
      load: (filter) => switch (filter.kind) {
        LedgerFilterKind.all => repository.getAll(),
        LedgerFilterKind.today => repository.getTodayOrders(),
        LedgerFilterKind.currentMonth => repository.getThisMonthOrders(),
        LedgerFilterKind.months => repository.search(
          startDate: filter.months!.startDate,
          endDate: filter.months!.endDate,
        ),
        LedgerFilterKind.search => repository.search(
          shopName: filter.keyword,
          orderNumber: filter.keyword,
        ),
        LedgerFilterKind.linked ||
        LedgerFilterKind.unlinked => repository.search(
          hasLinkedInvoice: filter.kind == LedgerFilterKind.linked,
        ),
      },
      date: (order) => DateFormatter.resolveLedgerDate(
        businessDate: order.orderDate,
        createdAt: order.createdAt,
      ),
      amount: (order) => order.amount,
      linked: (order) => order.hasInvoice,
      row: (context, order) => OrderLedgerRow(
        key: ValueKey('order-ledger-row-${order.id}'),
        order: order,
        onTap: (order.id ?? 0) > 0
            ? () => context.push('/orders/${order.id}')
            : null,
      ),
    );
  }
}
