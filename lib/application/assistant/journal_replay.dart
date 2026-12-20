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
  final files = <String>{};
  try {
    for (final entry in items) {
      if (entry.ledger != snapshot.ledger ||
          entry.active == redo ||
          now.difference(entry.time) > _lifetime) {
        throw _stale;
      }
      if (entry._link) continue;
      final active = entry._row['image_path'] as String;
      if (_target(root, entry.op, active).path != active) throw _stale;
      final source = File(entry.path!);
      final destination = redo
          ? File(active)
          : _retained(root, entry.op, active);
      if (redo) await _checkReinsert(db, entry);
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
      await tx.update('assistant_state', {'applying': 0});
    });
    LedgerCoordinator.didChange();
  } finally {
    for (final op in files) {
      await _finishFile(db, root, op);
    }
  }
}

/// Another record may have been added while this receipt was undone.
Future<void> _checkReinsert(DatabaseExecutor db, JournalEntry entry) async {
  for (final invoice in [false, true]) {
    final rows = await db.query(invoice ? 'invoices' : 'orders');
    final number = invoice ? 'invoice_number' : 'order_number';
    final name = invoice ? 'seller_name' : 'shop_name';
    final date = invoice ? 'invoice_date' : 'order_date';
    final amount = invoice ? 'total_amount' : 'amount';
    for (final row in rows) {
      if (invoice == entry._invoice) {
        final ref = (entry._row[number] as String?)?.trim() ?? '';
        if (ref.isNotEmpty && ref == row[number]) throw _duplicates;
        if (entry._row[name] != '' &&
            entry._row[name] == row[name] &&
            entry._row[date] == row[date] &&
            entry._row[amount] == row[amount]) {
          throw _duplicates;
        }
      }
      final source = File(row['image_path'] as String);
      if (await source.exists() &&
          await intakeDigest(source.path) == entry.hash) {
        throw _duplicates;
      }
    }
  }
}
