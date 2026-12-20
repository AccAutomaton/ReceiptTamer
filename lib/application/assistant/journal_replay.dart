part of 'journal.dart';

Future<void> _replay(
  Database db,
  Directory root,
  List<JournalEntry> items,
  bool redo,
  DateTime now,
) async {
  if (items.isEmpty || items.map((e) => e.seq).toSet().length != items.length) {
    throw _stale;
  }
  final snapshot = await LedgerSnapshot.read(db);
  items.sort((a, b) => redo ? a.seq.compareTo(b.seq) : b.seq.compareTo(a.seq));
  for (final entry in items) {
    if (entry.ledger != snapshot.ledger ||
        entry.active == redo ||
        now.difference(entry.time) > _lifetime) {
      throw _stale;
    }
  }
  final documents = items.where((e) => !e._link).toList();
  for (final entry in documents) {
    final active = entry._row['image_path'] as String;
    if (_target(root, entry.op, active).path != active) throw _stale;
  }
  if (redo && documents.isNotEmpty) await _checkReinsert(db, documents);

  final files = <String>{};
  try {
    for (final entry in documents) {
      final active = entry._row['image_path'] as String;
      final source = File(entry.path!);
      final destination = redo
          ? File(active)
          : _retained(root, entry.op, active);
      files.add(entry.op);
      await _copyChecked(root, entry.op, source, destination, entry.hash!);
    }
    await db.transaction((tx) async {
      await snapshot.check(tx);
      await tx.update('assistant_state', {'applying': 1});
      for (final entry in items) {
        final ref = await _versions(tx, entry._stamp.keys);
        if (ref.entries.any((e) => e.value != entry._stamp[e.key])) {
          throw _occupied;
        }
        final changed = await tx.update(
          _table,
          {'active': redo ? 1 : 0},
          where: 'seq=? AND op=? AND active=?',
          whereArgs: [entry.seq, entry.op, redo ? 0 : 1],
        );
        if (changed != 1) throw _stale;
        if (entry._link) {
          final bill = entry._payload['invoice'] as int,
              order = entry._payload['order'] as int;
          if (redo) {
            if (await _has(tx, 'order_id', order)) throw _occupied;
            for (final (table, id) in [('invoices', bill), ('orders', order)]) {
              if ((await tx.query(
                table,
                where: 'id=?',
                whereArgs: [id],
              )).isEmpty) {
                throw _occupied;
              }
            }
            await _holdReminder(tx, entry.seq, bill);
            await tx.insert(_links, {
              'invoice_id': bill,
              'order_id': order,
            }, conflictAlgorithm: ConflictAlgorithm.abort);
          } else {
            final count = await tx.delete(
              _links,
              where: 'invoice_id=? AND order_id=?',
              whereArgs: [bill, order],
            );
            if (count != 1) throw _occupied;
            await _returnReminder(tx, entry, bill);
          }
        } else {
          final table = entry._invoice ? 'invoices' : 'orders';
          final rows = await tx.query(
            table,
            where: 'id=?',
            whereArgs: [entry._id],
          );
          if (redo) {
            if (rows.isNotEmpty) throw _occupied;
            await tx.insert(
              table,
              entry._row,
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
            if (entry._invoice) {
              await _returnReminder(tx, entry, entry._id);
            } else {
              // Read from the transaction, never from a previously opened
              // history view. The user may have cleared all learning meanwhile.
              await tx.rawInsert(
                '''
                INSERT INTO assistant_order_basis(order_id,delivery,billable,manual)
                SELECT ?,delivery,billable,? FROM assistant_replay_basis WHERE seq=?
              ''',
                [entry._id, ref['o${entry._id}'], entry.seq],
              );
              await tx.delete(
                'assistant_replay_basis',
                where: 'seq=?',
                whereArgs: [entry.seq],
              );
            }
          } else {
            if (rows.length != 1 ||
                entry._row.entries.any((e) => rows.first[e.key] != e.value) ||
                await _has(
                  tx,
                  entry._invoice ? 'invoice_id' : 'order_id',
                  entry._id,
                )) {
              throw _occupied;
            }
            if (entry._invoice) {
              await _holdReminder(tx, entry.seq, entry._id);
            } else {
              await tx.rawInsert(
                '''
                INSERT INTO assistant_replay_basis(seq,delivery,billable)
                SELECT ?,delivery,billable FROM assistant_order_basis
                WHERE order_id=? AND manual=?
              ''',
                [entry.seq, entry._id, ref['o${entry._id}']],
              );
            }
            await tx.delete(table, where: 'id=?', whereArgs: [entry._id]);
          }
        }
      }
      final batches = {
        for (final e in items)
          if (e.kind == 'order') e.batch: e,
      };
      for (final step in batches.values) {
        await _orderReminders(tx, step, redo: redo);
      }
      await tx.update('assistant_state', {'applying': 0});
    });
    LedgerCoordinator.didChange();
  } finally {
    for (final op in files) {
      await _finishFile(db, root, op);
    }
  }
}

/// A new order can surface an older unlinked invoice. Its reminder belongs
/// to the order batch only while a combination using that batch is available.
/// Never disturb a reminder owned by an earlier intake or by a new invoice.
Future<void> _orderReminders(
  DatabaseExecutor tx,
  JournalEntry step, {
  required bool redo,
}) async {
  final rows = redo
      ? await tx.rawQuery(
          '''
    SELECT p.invoice_id AS id FROM assistant_replay_pending p
    JOIN assistant_journal j ON p.seq=j.seq
    WHERE j.kind='order' AND j.batch=? AND p.batch=j.batch
  ''',
          [step.batch],
        )
      : await tx.rawQuery('$_pendingBills AND p.batch=?', [step.batch]);
  if (rows.isEmpty) return;
  final older = {for (final row in rows) row['id'] as int};
  final orders = <int>{};
  for (final row in await tx.query(
    _table,
    columns: ['kind', 'payload', 'active'],
    where: "batch=? AND kind IN ('order','invoice')",
    whereArgs: [step.batch],
  )) {
    final id = (jsonDecode(row['payload'] as String) as Map)['id'] as int;
    if (row['kind'] == 'invoice') {
      older.remove(id);
    } else if (row['active'] == 1) {
      orders.add(id);
    }
  }
  if (older.isEmpty) return;
  final candidates = orders.isEmpty
      ? <PairPreview>[]
      : await PairReview.saved(tx, older);
  final relevant = {
    for (final p in candidates)
      if (p.candidateOrders.any(orders.contains)) p.invoice.key,
  };
  if (redo) {
    for (final id in relevant) {
      await _returnReminder(tx, step, id);
    }
  } else {
    for (final id in older.difference(relevant)) {
      await _holdReminder(tx, step.seq, id);
    }
  }
}

/// A replay may combine receipts which never coexisted. Compare their
/// normalized fields to one another as well as to the current ledger.
/// Only files matching a candidate size need to be read, at most once.
Future<void> _checkReinsert(
  DatabaseExecutor db,
  List<JournalEntry> documents,
) async {
  final references = <(bool, String)>{};
  final amounts = <(bool, String, String), List<double>>{};
  final digests = <String>{};
  final sizes = <int>{};

  void checkFields(bool invoice, Map<String, Object?> row, {bool add = false}) {
    String text(String key) =>
        DuplicateDetectionService.normalizeText(row[key] as String? ?? '');
    final ref = text(invoice ? 'invoice_number' : 'order_number');
    if (ref.isNotEmpty) {
      if (references.contains((invoice, ref))) throw _duplicates;
      if (add) references.add((invoice, ref));
    }
    final party = text(invoice ? 'seller_name' : 'shop_name');
    final date = DuplicateDetectionService.normalizeDate(
      row[invoice ? 'invoice_date' : 'order_date'] as String?,
    );
    final amount =
        (row[invoice ? 'total_amount' : 'amount'] as num?)?.toDouble() ?? 0.0;
    if (party.isEmpty || date.isEmpty || amount <= 0) return;
    final key = (invoice, party, date);
    if (amounts[key]?.any(
          (v) => DuplicateDetectionService.sameAmount(v, amount),
        ) ==
        true) {
      throw _duplicates;
    }
    if (add) (amounts[key] ??= []).add(amount);
  }

  for (final entry in documents) {
    if (!digests.add(entry.hash!)) throw _duplicates;
    checkFields(entry._invoice, entry._row, add: true);
    final source = await File(entry.path!).stat();
    if (source.type != FileSystemEntityType.file) throw _changed;
    sizes.add(source.size);
  }
  final paths = <String>{};
  for (final invoice in [false, true]) {
    final rows = await db.query(invoice ? 'invoices' : 'orders');
    for (final row in rows) {
      checkFields(invoice, row);
      final path = (row['image_path'] as String).trim();
      if (path.isNotEmpty) paths.add(path);
    }
  }
  for (final path in paths) {
    final source = await File(path).stat();
    if (source.type == FileSystemEntityType.file &&
        sizes.contains(source.size) &&
        digests.contains(await intakeDigest(path))) {
      throw _duplicates;
    }
  }
}
