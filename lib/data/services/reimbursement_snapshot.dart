import 'package:flutter/foundation.dart' show setEquals;

import '../models/invoice.dart';
import '../models/order.dart';
import '../repositories/invoice_repository.dart';
import '../repositories/order_repository.dart';
import 'ledger_coordinator.dart';

/// The confirmed set of invoices and their orders, shared by every material
/// and retry. Load it inside the same ledger revision as the selection.
final class ReimbursementSnapshot {
  const ReimbursementSnapshot._(this.invoices, this._orders, this._links);

  final List<Invoice> invoices;
  final Map<int, Order> _orders;
  final Map<int, List<int>> _links;

  Future<Order?> order(int id) async => _orders[id];
  Future<List<int>> orderIdsForInvoice(int id) async => _links[id] ?? const [];

  static Future<ReimbursementSnapshot> load({
    required InvoiceRepository invoiceRepository,
    required OrderRepository orderRepository,
    required List<int> invoiceIds,
    required List<int> orderIds,
  }) async {
    final selection = invoiceIds.toSet().toList(growable: false);
    final expected = orderIds.toSet();
    if (selection.isEmpty || expected.isEmpty) throw const LedgerChanged();

    final links = await invoiceRepository.getOrderIdsForInvoices(selection);
    final linked = <int>{};
    for (final id in selection) {
      final ids = links[id];
      if (ids == null || ids.isEmpty || ids.any(linked.contains)) {
        throw const LedgerChanged();
      }
      linked.addAll(ids);
    }
    if (!setEquals(expected, linked)) throw const LedgerChanged();

    final invoices = {
      for (final invoice in await invoiceRepository.getByIds(selection))
        invoice.id: invoice,
    };
    final orders = {
      for (final order in await orderRepository.getByIds(expected.toList()))
        if (order.id != null) order.id!: order,
    };
    if (!selection.every(invoices.containsKey) ||
        !expected.every(orders.containsKey)) {
      throw const LedgerChanged();
    }
    return ReimbursementSnapshot._(
      List.unmodifiable(selection.map((id) => invoices[id]!)),
      orders,
      {for (final id in selection) id: List.unmodifiable(links[id]!)},
    );
  }
}
