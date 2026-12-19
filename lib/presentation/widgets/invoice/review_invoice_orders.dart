import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models/invoice.dart';
import '../../../data/services/ledger_coordinator.dart';
import '../../providers/invoice_provider.dart';
import '../../providers/order_provider.dart';
import 'relation_transfer_dialog.dart';

/// Both directions use the same review. Only the final, reviewed set of
/// relations is written. No receipt field or attachment is re-saved.
Future<bool> reviewInvoiceOrders({
  required BuildContext context,
  required WidgetRef ref,
  required Invoice invoice,
  required int generation,
  required int revision,
  required Set<int> before,
  required Set<int> after,
}) async {
  if (setEquals(before, after)) return false;
  final id = invoice.id!;
  final added = after.difference(before);
  final removed = before.difference(after);
  final receipts = ref.read(orderRepositoryProvider);
  final bills = ref.read(invoiceRepositoryProvider);

  Future<void> verify() async {
    if (generation != LedgerCoordinator.generation ||
        revision != LedgerCoordinator.revision ||
        await bills.getById(id) != invoice ||
        !setEquals(before, (await bills.getOrderIdsForInvoice(id)).toSet())) {
      throw const LedgerChanged();
    }
  }

  await verify();
  final changed = {...added, ...removed};
  final orders = await receipts.getByIds(changed.toList());
  if (!setEquals(changed, orders.map((order) => order.id).toSet())) {
    throw const LedgerChanged();
  }
  final previous = await receipts.getInvoiceIdsForOrders(added.toList());
  final sourceIds = previous.values.expand((ids) => ids).toSet()..remove(id);
  final sources = await Future.wait(sourceIds.map(bills.getById));
  final byId = {
    for (final source in sources.whereType<Invoice>()) source.id!: source,
  };
  if (byId.length != sourceIds.length ||
      revision != LedgerCoordinator.revision) {
    throw const LedgerChanged();
  }
  if (!context.mounted || ModalRoute.isCurrentOf(context) == false) {
    return false;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  final confirmed = await showInvoiceRelationTransferDialog(
    context: context,
    targetLabel: invoiceRelationLabel(invoice),
    targetInvoice: invoice,
    retained: before.intersection(after).length,
    items: [
      for (final order in orders)
        if (added.contains(order.id))
          InvoiceRelationTransferItem(
            order: order,
            sourceInvoices: [
              for (final source in previous[order.id] ?? const <int>{})
                if (source != id) byId[source]!,
            ],
          ),
    ],
    removed: orders.where((order) => removed.contains(order.id)).toList(),
  );
  if (!confirmed || !context.mounted) return false;
  return LedgerCoordinator.run(
    () async {
      await verify();
      if (!context.mounted) return false;
      await ref
          .read(invoiceProvider.notifier)
          .updateOrderRelations(id, after.toList());
      return true;
    },
    generation: generation,
    revision: revision,
  );
}
