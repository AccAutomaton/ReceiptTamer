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
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS assistant_timeline (
      id INTEGER PRIMARY KEY AUTOINCREMENT, at_ms INTEGER NOT NULL,
      kind TEXT NOT NULL, body TEXT NOT NULL, data TEXT NOT NULL, batch TEXT UNIQUE)''',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS assistant_by_time ON assistant_timeline(at_ms)',
    );
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_query_pages (
      entry_id INTEGER NOT NULL, page INTEGER NOT NULL, data TEXT NOT NULL,
      PRIMARY KEY(entry_id, page))''');
    // A rewind, overwrite or credential redaction retires its result pages
    // in the same transaction, including on connections without foreign keys.
    await db.execute('''CREATE TRIGGER IF NOT EXISTS rt_delete_query_pages
      AFTER DELETE ON assistant_timeline WHEN OLD.kind='tool' BEGIN
      DELETE FROM assistant_query_pages WHERE entry_id=OLD.id;
    END''');
    await db.execute('''CREATE TRIGGER IF NOT EXISTS rt_retire_query_pages
      AFTER UPDATE OF kind ON assistant_timeline WHEN OLD.kind='tool' AND NEW.kind!='tool' BEGIN
      DELETE FROM assistant_query_pages WHERE entry_id=OLD.id;
    END''');
    // The clear watermark outlives a rewind that removes the visible marker.
    // A snapshot is replaceable. Neither it nor this cursor belongs in a ZIP.
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS assistant_runtime (
      id INTEGER PRIMARY KEY CHECK(id=1), generation INTEGER NOT NULL DEFAULT 0,
      floor_id INTEGER NOT NULL DEFAULT 0, revision INTEGER NOT NULL DEFAULT 0,
      turn_id INTEGER NOT NULL DEFAULT 0, cursor INTEGER NOT NULL DEFAULT 0,
      owner TEXT, status TEXT NOT NULL DEFAULT 'idle', format TEXT, snapshot TEXT)''',
    );
    await db.execute(
      """INSERT OR IGNORE INTO assistant_runtime(id, floor_id)
      SELECT 1, COALESCE(MAX(id), 0) FROM assistant_timeline WHERE kind='clear'""",
    );
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_episodes (
      session TEXT NOT NULL, episode TEXT NOT NULL, part INTEGER NOT NULL,
      payload BLOB NOT NULL, PRIMARY KEY(session, episode, part))''');
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS assistant_preferences (
      topic TEXT PRIMARY KEY, value TEXT NOT NULL, source INTEGER NOT NULL, changed INTEGER NOT NULL)''',
    );
    await _learning(db);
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

  // Additive local tables installed on every open, including existing v3
  // ledgers. Neither learning data nor prior authorizations are portable.
  static Future<void> _learning(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_save (
      id INTEGER PRIMARY KEY CHECK(id=1))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_grants (
      seller TEXT PRIMARY KEY, shop TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_learning (
      invoice_id INTEGER PRIMARY KEY, seller TEXT NOT NULL, stamp TEXT,
      observed_ms INTEGER, correct INTEGER, category TEXT)''');

    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_order_basis (
      order_id INTEGER PRIMARY KEY, delivery INTEGER, billable INTEGER,
      manual INTEGER NOT NULL)''');
    // Inactive orders stay out of matching. Their source amounts live only as
    // long as the corresponding local undo record, or until learning is cleared.
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_replay_basis (
      seq INTEGER PRIMARY KEY REFERENCES assistant_journal(seq) ON DELETE CASCADE,
      delivery INTEGER, billable INTEGER)''');
    // Inactive reminders only survive for the duration of their journal step.
    await db.execute('''CREATE TABLE IF NOT EXISTS assistant_replay_pending (
      seq INTEGER NOT NULL REFERENCES assistant_journal(seq) ON DELETE CASCADE,
      batch TEXT NOT NULL, invoice_id INTEGER NOT NULL,
      PRIMARY KEY(seq, batch, invoice_id))''');
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS assistant_pending_links (
      batch TEXT NOT NULL, invoice_id INTEGER NOT NULL, PRIMARY KEY(batch,invoice_id))''',
    );
    await db.execute(
      '''CREATE TRIGGER IF NOT EXISTS rt_forget_basis AFTER DELETE ON orders BEGIN
      DELETE FROM assistant_order_basis WHERE order_id=OLD.id;
    END''',
    );
    await db.execute(
      '''CREATE TRIGGER IF NOT EXISTS rt_forget_pending AFTER DELETE ON invoices BEGIN
      DELETE FROM assistant_pending_links WHERE invoice_id=OLD.id;
    END''',
    );

    // Keep a non-voting seller fingerprint for invalidated invoices. A redo
    // must neither restore a vote nor allow a later correction to go unnoticed.
    for (final table in ['orders', 'invoices', 'invoice_order_relations']) {
      for (final event in ['INSERT', 'UPDATE', 'DELETE']) {
        if (event == 'INSERT' && table != 'invoice_order_relations') continue;
        final ids = switch (table) {
          'orders' =>
            'SELECT invoice_id FROM invoice_order_relations WHERE order_id=OLD.id',
          'invoices' => 'OLD.id',
          _ => [
            if (event != 'INSERT') 'SELECT OLD.invoice_id',
            if (event != 'DELETE') ...[
              'SELECT NEW.invoice_id',
              'SELECT invoice_id FROM invoice_order_relations WHERE order_id=NEW.order_id',
            ],
          ].join(' UNION '),
        };
        await db.execute(
          '''CREATE TRIGGER IF NOT EXISTS rt_learning_${table}_$event
          BEFORE $event ON $table BEGIN
          DELETE FROM assistant_grants WHERE seller IN
            (SELECT seller FROM assistant_learning WHERE invoice_id IN ($ids)
             AND (stamp IS NOT NULL OR observed_ms IS NULL));
          UPDATE assistant_learning SET stamp=NULL,observed_ms=NULL,correct=NULL,category=NULL
            WHERE invoice_id IN ($ids);
        END''',
        );
      }
    }
  }

  static Future<void> clearLearning(DatabaseExecutor db) async {
    await db.delete('assistant_grants');
    await db.delete('assistant_learning');
    await db.delete('assistant_order_basis');
    await db.delete('assistant_replay_basis');
  }

  static Future<String> identity(DatabaseExecutor db) async =>
      (await db.query('assistant_state', columns: ['ledger'])).single['ledger']
          as String;
  static Future<void> reset(DatabaseExecutor db) async {
    await install(db);
    await clearLearning(db);
    await db.delete('assistant_timeline');
    await db.delete('assistant_runtime');
    await db.delete('assistant_episodes');
    await db.insert('assistant_runtime', {'id': 1});
    await db.delete('assistant_preferences');
    await db.delete('assistant_save');
    await db.delete('assistant_pending_links');
    await db.delete('assistant_replay_pending');
    await db.delete('assistant_journal');
    await db.delete('assistant_versions');
    await db.update('assistant_state', {
      'ledger': const Uuid().v4(),
      'revision': 0,
      'applying': 0,
    });
  }
}
