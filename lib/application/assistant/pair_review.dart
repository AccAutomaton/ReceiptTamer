import 'package:sqflite/sqflite.dart';

import '../../data/datasources/database/database_helper.dart';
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
    if (d == null || amount is! num || amount <= 0 || !amount.isFinite) {
      return null;
    }
    return PairItem(
      row[invoice ? 'invoice_id' : 'id'] as int,
      row[invoice ? 'seller_name' : 'shop_name']?.toString() ?? '',
      (amount * 100).round(),
      DateTime(d.year, d.month, d.day),
      version: row[invoice ? 'ticket_version' : 'updated_at'] as String?,
    );
  }

  static Future<List<PairHistory>> history(DatabaseExecutor db) async {
    final rows = await db.rawQuery('''
    SELECT o.*,i.id AS invoice_id,i.seller_name,i.total_amount,i.invoice_date,
           i.updated_at AS ticket_version
    FROM invoices i JOIN invoice_order_relations r ON r.invoice_id=i.id
    JOIN orders o ON o.id=r.order_id ORDER BY i.id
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

  Future<List<PairPreview>> preview(List<IntakeDraft> drafts) async {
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
    final db = database ?? await DatabaseHelper().database;
    return db.readTransaction((tx) async {
      var complete = true;
      if (orders.isNotEmpty) {
        final existing = await tx.rawQuery(
          '''SELECT *, i.id AS invoice_id, i.updated_at AS ticket_version
          FROM invoices i WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.invoice_id=i.id)
          ORDER BY invoice_date DESC, id DESC LIMIT 51''',
        );
        if (existing.length > 50) complete = false;
        for (final row in existing.take(50)) {
          final bill = item(row, true);
          if (bill != null) invoices.add(bill);
        }
      }
      if (invoices.isEmpty) return <PairPreview>[];
      final candidates = await tx.rawQuery('''SELECT * FROM orders o
          WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.order_id=o.id)
          ORDER BY order_date DESC, id DESC LIMIT 151''');
      if (candidates.length > 150) complete = false;
      for (final row in candidates.take(150)) {
        final order = item(row, false);
        if (order != null) {
          orders.add(order);
        } else {
          complete = false;
        }
      }
      final past = await history(tx);
      final out = const Pairing().suggest(
        invoices,
        orders,
        past,
        complete: complete,
      );
      // Do not propose unrelated historical work while importing a new order.
      for (final p in out.where((p) => p.invoice.key > 0)) {
        p.choices.removeWhere((c) => c.orders.every((o) => o.key > 0));
      }
      return out
          .where((p) => p.invoice.key < 0 || p.choices.isNotEmpty)
          .toList();
    });
  }
}
