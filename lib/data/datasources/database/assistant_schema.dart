import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// These records only exist on this device. Never import this schema from a ZIP.
abstract final class AssistantSchema {
  static Future<void> install(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_state (
      id INTEGER PRIMARY KEY CHECK(id=1), ledger TEXT NOT NULL, applying INTEGER NOT NULL DEFAULT 0,
      revision INTEGER NOT NULL DEFAULT 0)''');
    await db.rawInsert(
      'INSERT OR IGNORE INTO assistant_state(id,ledger) VALUES(1,?)',
      [const Uuid().v4()],
    );
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_versions (
      ref TEXT PRIMARY KEY, manual INTEGER NOT NULL)''');
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS assistant_journal (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, op TEXT UNIQUE NOT NULL, batch TEXT NOT NULL,
      branch TEXT NOT NULL, turn INTEGER NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL,
      stamp TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1, at_ms INTEGER NOT NULL)''',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS assistant_by_batch ON assistant_journal(batch)',
    );
    for (final table in ['orders', 'invoices', 'invoice_order_relations']) {
      for (final action in ['INSERT', 'UPDATE', 'DELETE']) {
        final record = action == 'DELETE' ? 'OLD' : 'NEW';
        final refs = table == 'orders'
            ? ["'o'||$record.id"]
            : table == 'invoices'
            ? ["'i'||$record.id"]
            : [
                "'i'||$record.invoice_id",
                "'o'||$record.order_id",
                if (action == 'UPDATE') ...[
                  "'i'||OLD.invoice_id",
                  "'o'||OLD.order_id",
                ],
              ];
        // Avoid UPSERT syntax on older Android SQLite. Reverting a manual edit
        // to its previous value must still invalidate prior assistant receipts.
        await db.execute(
          '''CREATE TRIGGER IF NOT EXISTS rt_${table}_$action AFTER $action ON $table BEGIN
          UPDATE assistant_state SET revision=revision+1;
          ${refs.map((ref) => "DELETE FROM assistant_versions WHERE ref=$ref AND (SELECT applying FROM assistant_state)=0; INSERT INTO assistant_versions(ref,manual) SELECT $ref, revision FROM assistant_state WHERE applying=0;").join('\n')}
        END''',
        );
      }
    }
  }

  static Future<String> identity(DatabaseExecutor db) async =>
      (await db.query('assistant_state', columns: ['ledger'])).single['ledger']
          as String;
  static Future<void> reset(DatabaseExecutor db) async {
    await install(db);
    await db.delete('assistant_journal');
    await db.delete('assistant_versions');
    await db.update('assistant_state', {
      'ledger': const Uuid().v4(),
      'revision': 0,
      'applying': 0,
    });
  }
}
