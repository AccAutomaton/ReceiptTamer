import 'package:sqflite/sqflite.dart';

import '../../data/datasources/database/database_helper.dart';
import '../../data/services/ledger_coordinator.dart';
import 'intake.dart';
import 'pairing.dart';

class PairReview {
  const PairReview({this.database});
  final Database? database;

  static PairItem? item(Map<String, Object?> row, bool invoice) {
    final d = DateTime.tryParse(
      row[invoice ? 'invoice_date' : 'order_date']?.toString() ?? '',
    );
    final amount = row[invoice ? 'total_amount' : 'amount'];
    final id = row[invoice ? 'invoice_id' : 'id'];
    if (d == null ||
        id is! int ||
        id <= 0 ||
        amount is! num ||
        amount <= 0 ||
        !amount.isFinite) {
      return null;
    }
    final cents = amount.toDouble() * 100;
    if (cents < 0.5 || cents > 0x1fffffffffffff) return null;
    return PairItem(
      id,
      row[invoice ? 'seller_name' : 'shop_name']?.toString() ?? '',
      cents.round(),
      DateTime(d.year, d.month, d.day),
      version: row[invoice ? 'ticket_version' : 'updated_at'] as String?,
      delivery: row['_delivery'] as int?,
      billable: row['_billable'] as int?,
    );
  }

  static const _basisColumns =
      ', b.delivery AS _delivery, b.billable AS _billable';
  static const _basisJoin = """
      LEFT JOIN assistant_versions v ON v.ref='o'||o.id
      LEFT JOIN assistant_order_basis b ON b.order_id=o.id AND b.manual=COALESCE(v.manual,0)""";

  static Future<List<PairHistory>> history(
    DatabaseExecutor db, {
    bool withBasis = false,
  }) async {
    final rows = await db.rawQuery('''
    SELECT o.*,i.id AS invoice_id,i.seller_name,i.total_amount,i.invoice_date,
           i.updated_at AS ticket_version ${withBasis ? _basisColumns : ''}
    FROM invoices i JOIN invoice_order_relations r ON r.invoice_id=i.id
    JOIN orders o ON o.id=r.order_id
    ${withBasis ? _basisJoin : ''}
    ORDER BY i.id, o.id
    ''');
    final bills = <int, PairItem>{};
    final orders = <int, List<PairItem>>{};
    final incomplete = <int>{};
    for (final row in rows) {
      final bill = item(row, true), order = item(row, false);
      if (bill == null) continue;
      if (order == null) {
        incomplete.add(bill.key);
        continue;
      }
      bills[bill.key] = bill;
      (orders[bill.key] ??= []).add(order);
    }
    return [
      for (final bill in bills.values)
        if (!incomplete.contains(bill.key))
          PairHistory(bill, orders[bill.key]!),
    ];
  }

  Future<List<PairPreview>> preview(List<IntakeDraft> drafts) {
    if (!drafts.any((draft) => draft.canSave)) return Future.value([]);
    return LedgerCoordinator.run(() async {
      final db = database ?? await DatabaseHelper().database;
      return db.readTransaction((tx) => inTransaction(tx, drafts));
    }, generation: LedgerCoordinator.generation);
  }

  /// Reuse the writer's exact snapshot. Never open another database or
  /// transaction from within the caller's transaction.
  static Future<List<PairPreview>> inTransaction(
    DatabaseExecutor tx,
    List<IntakeDraft> drafts,
  ) async {
    final invoices = <PairItem>[], orders = <PairItem>[];
    for (final (index, d) in drafts.indexed) {
      if (!d.canSave) continue;
      final dt = d.date!;
      (d.isInvoice ? invoices : orders).add(
        PairItem(
          -index - 1,
          d.name,
          d.amountCents!,
          DateTime(dt.year, dt.month, dt.day),
          delivery: d.deliveryCents,
          billable: d.billableCents,
        ),
      );
    }
    if (invoices.isEmpty && orders.isEmpty) return [];
    return _search(
      tx,
      invoices,
      orders,
      complete: invoices.length + orders.length == drafts.length,
    );
  }

  /// A saved batch now consists entirely of positive IDs. Include its tickets
  /// first even when they are older than the normal competition window.
  static Future<List<PairPreview>> saved(
    DatabaseExecutor tx,
    Set<int> invoiceIds,
  ) async {
    final requested = invoiceIds.where((id) => id > 0).toSet();
    if (requested.isEmpty) return [];
    return _search(tx, [], [], requested: requested);
  }

  /// Skip competing invoices when checking reminder eligibility. Only IDs
  /// leave this method, so this narrower search cannot authorize linking.
  static Future<Map<int, Set<int>>> candidateOrders(
    DatabaseExecutor tx,
    Set<int> invoices,
  ) async {
    if (invoices.isEmpty) return {};
    final found = await _search(
      tx,
      [],
      [],
      requested: invoices,
      candidatesOnly: true,
    );
    return {for (final p in found) p.invoice.key: p.candidateOrders};
  }

  static const _unlinked = '''
    SELECT i.*, i.id AS invoice_id, i.updated_at AS ticket_version
    FROM invoices i WHERE NOT EXISTS (
      SELECT 1 FROM invoice_order_relations r WHERE r.invoice_id=i.id)
  ''';

  static Future<List<PairPreview>> _search(
    DatabaseExecutor tx,
    List<PairItem> invoices,
    List<PairItem> orders, {
    bool complete = true,
    Set<int>? requested,
    bool candidatesOnly = false,
  }) async {
    // Even when only a new invoice is being imported, an unlinked older
    // invoice can already be a candidate for the same existing order.
    final wanted = requested?.toList() ?? const <int>[];
    for (var start = 0; start < wanted.length; start += 400) {
      final ids = wanted.skip(start).take(400).toList();
      final placeholders = List.filled(ids.length, '?').join(',');
      final rows = await tx.rawQuery(
        '$_unlinked AND i.id IN ($placeholders) ORDER BY i.invoice_date DESC, i.id DESC',
        ids,
      );
      for (final row in rows) {
        final invoice = item(row, true);
        if (invoice != null) invoices.add(invoice);
      }
    }
    if (requested != null && invoices.isEmpty) return [];
    if (invoices.length < wanted.length) complete = false;
    if (!candidatesOnly) {
      final existing = await tx.rawQuery(
        '$_unlinked ORDER BY i.invoice_date DESC, i.id DESC LIMIT ?',
        [51 + wanted.length],
      );
      var count = 0;
      for (final row in existing) {
        if (requested?.contains(row['invoice_id']) ?? false) continue;
        if (++count > 50) {
          complete = false;
          break;
        }
        final bill = item(row, true);
        if (bill == null) {
          complete = false;
        } else {
          invoices.add(bill);
        }
      }
    }
    if (invoices.isEmpty) return [];
    final tables = await tx.rawQuery("""
      SELECT name FROM sqlite_master WHERE type='table'
        AND name IN ('assistant_order_basis', 'assistant_versions', 'assistant_learning')
    """);
    // Legacy ledgers contain just the three business tables. Never revive a
    // stale deduction after the user has edited the order or its ownership.
    final names = {for (final row in tables) row['name']};
    final basis =
        names.contains('assistant_order_basis') &&
        names.contains('assistant_versions');
    // The learning screen still needs unverified links, but automatic and
    // invalidated results cannot influence the next suggestion's ranking.
    final excluded = names.contains('assistant_learning')
        ? {
            for (final row in await tx.query(
              'assistant_learning',
              columns: ['invoice_id'],
              where: 'stamp IS NULL AND observed_ms IS NULL',
            ))
              row['invoice_id'],
          }
        : const <int>{};
    final candidates = await tx.rawQuery('''
      SELECT o.* ${basis ? _basisColumns : ''}
      FROM orders o
      ${basis ? _basisJoin : ''}
      WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.order_id=o.id)
      ORDER BY o.order_date DESC, o.id DESC LIMIT 151
    ''');
    if (candidates.length > 150) complete = false;
    for (final row in candidates.take(150)) {
      final order = item(row, false);
      if (order == null) {
        complete = false;
      } else {
        orders.add(order);
      }
    }
    final out = const Pairing().suggest(
      invoices,
      orders,
      [
        for (final h in await history(tx))
          if (!excluded.contains(h.invoice.key)) h,
      ],
      complete: complete,
      currentBatchOnly: requested == null,
    );
    if (requested == null) return out;
    return out.where((p) => requested.contains(p.invoice.key)).toList();
  }
}
