part of 'journal.dart';

/// Only the requested page belongs in model state and in the chat feed.
/// Keep the full query as immutable rows owned by its original receipt.
class _QueryPages {
  static const table = 'assistant_query_pages';
  static const limit = 64;
  static const _maxBytes = 256 * 1024;
  static const _tools = {'find_duplicates', 'list_attachments'};

  static List<ChatData>? records(ChatData data) {
    if (!_tools.contains(data['tool']) || data['pages'] != null) return null;
    final rows = data['result']?['records'];
    if (rows is! List || rows.length <= limit) return null;
    return rows.cast<ChatData>();
  }

  static ChatData preview(ChatData data, List<ChatData> rows) {
    final offset = data['args']?['offset'] as int? ?? 0;
    final requested = rows.skip(offset).take(20).toList();
    return {
      ...data,
      'pages': true,
      'result': {
        ...data['result'] as ChatData,
        'count': rows.length,
        'records': requested,
        if (offset + requested.length < rows.length)
          'next_offset': offset + requested.length,
      },
    };
  }

  static Future<void> write(Transaction tx, int id, List<ChatData> rows) async {
    final batch = tx.batch();
    for (var start = 0; start < rows.length; start += limit) {
      batch.insert(table, {
        'entry_id': id,
        'page': start ~/ limit,
        'data': jsonEncode(rows.skip(start).take(limit).toList()),
      });
    }
    await batch.commit(noResult: true);
  }

  static Future<void> visit(
    DatabaseExecutor tx,
    int id,
    int count,
    void Function(List<ChatData>) receive,
  ) async {
    var total = 0;
    var page = 0;
    while (total < count) {
      final pages = await tx.query(
        table,
        columns: ['page', 'data'],
        where: 'entry_id=? AND page>=?',
        whereArgs: [id, page],
        orderBy: 'page',
        limit: 8,
      );
      if (pages.isEmpty) throw _stale;
      for (final record in pages) {
        if (record['page'] != page++) throw _stale;
        final rows = (jsonDecode(record['data'] as String) as List)
            .cast<ChatData>();
        if (rows.isEmpty || rows.length + total > count) throw _stale;
        total += rows.length;
        receive(rows);
      }
    }
  }

  /// An older build could put every pairwise match in one SQLite row.
  /// Read it in byte slices, never materializing a huge Android cursor row.
  static Future<void> migrate(Database db) async {
    final legacy = await db.rawQuery(
      """
      SELECT id, length(CAST(data AS BLOB)) AS bytes FROM $_timeline
      WHERE kind='tool' AND batch IS NULL AND length(CAST(data AS BLOB))>?
        AND (instr(data,'"tool":"find_duplicates"') > 0
          OR instr(data,'"tool":"list_attachments"') > 0)
    """,
      [_maxBytes],
    );
    for (final row in legacy) {
      final id = row['id'] as int;
      final size = row['bytes'] as int;
      await db.transaction((tx) async {
        final buffer = BytesBuilder(copy: false);
        for (var i = 0; i < size; i += _maxBytes) {
          final chunk = await tx.rawQuery(
            'SELECT substr(CAST(data AS BLOB), ?, ?) AS part FROM $_timeline WHERE id=?',
            [i + 1, _maxBytes, id],
          );
          buffer.add(chunk.single['part'] as Uint8List);
        }
        final data = jsonDecode(utf8.decode(buffer.takeBytes())) as ChatData;
        final rows = records(data);
        if (rows == null) return;
        await tx.update(
          _timeline,
          {'data': jsonEncode(preview(data, rows))},
          where: 'id=?',
          whereArgs: [id],
        );
        await write(tx, id, rows);
      });
    }
  }
}
