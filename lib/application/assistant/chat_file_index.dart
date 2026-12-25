part of 'journal.dart';

extension ChatFileIndex on ChatHistory {
  /// Scan only messages from this context. The index is reconstructed from
  /// durable receipts, so a rewind never leaves an obsolete "recorded" flag.
  Future<List<ChatData>> attachmentIndex({
    required bool all,
    required int turn,
  }) => run(
    (db) => db.transaction((tx) async {
      final floor = await ChatAgentStorage.floor(tx);
      final snapshots = <String, ChatData>{};
      final matches = <String, ChatData>{};
      void rememberMatches(List<ChatData> records) {
        for (final record in records) {
          if (record['source_file_id'] case String file) {
            matches.putIfAbsent(file, () => record);
          }
        }
      }

      final result = <ChatData>[];
      int? before;
      do {
        final rows = await tx.query(
          _timeline,
          columns: ['id', 'kind', 'data'],
          where:
              "id>? AND (((kind='user' OR batch IS NOT NULL) AND instr(data,?)>0) "
              "OR (kind='tool' AND instr(data,?)>0)) ${before == null ? '' : 'AND id<?'}",
          whereArgs: [floor, '"file_id":', '"tool":"find_duplicates"', ?before],
          orderBy: 'id DESC',
          limit: 12,
        );
        for (final row in rows) {
          final data = jsonDecode(row['data'] as String) as ChatData;
          if (row['kind'] == 'tool') {
            if (data['tool'] == 'find_duplicates') {
              if (data['pages'] == true) {
                await _QueryPages.visit(
                  tx,
                  row['id'] as int,
                  data['result']['count'],
                  rememberMatches,
                );
              } else {
                rememberMatches(
                  (data['result']?['records'] as List? ?? const [])
                      .cast<ChatData>(),
                );
              }
              continue;
            }
            final file = data['args']?['file_id'];
            if (file is String && data['result'] is ChatData) {
              snapshots.putIfAbsent(file, () => data['result']);
            }
            continue;
          }
          final attachments = (data['files'] as List? ?? const [])
              .cast<ChatData>();
          for (final file in attachments) {
            final id = file['file_id'];
            final saved = snapshots[id];
            final match = matches[id];
            final issue = saved != null
                ? null
                : file['error'] ?? match?['reason'];
            final status = saved != null
                ? 'recorded'
                : file['unreadable'] == true
                ? 'unreadable'
                : data['rewound'] == true
                ? 'rewound'
                : match?['rule'] == 'identicalAttachment'
                ? 'duplicate'
                : issue != null || file['warnings'] != null
                ? 'review'
                : 'read';
            result.add({
              'file_id': id,
              'name': file['name'],
              'ext': file['ext'],
              'pdf': file['pdf'],
              'current': row['id'] == turn,
              'status': status,
              'issue': ?issue,
              if (saved == null) 'warnings': ?file['warnings'],
              if (saved != null) ...{'kind': saved['kind'], 'id': saved['id']},
            });
          }
          if (!all && result.isNotEmpty) break;
        }
        if (rows.length < 12 || !all && result.isNotEmpty) break;
        before = rows.last['id'] as int;
      } while (true);
      // The original receipt proves a write, not that it still exists or is
      // still linked. Check the current ledger without changing the receipt.
      for (final bill in [false, true]) {
        final kind = bill ? 'invoice' : 'order';
        final table = bill ? 'invoices' : 'orders';
        final batch = result
            .where((e) => e['kind'] == kind && e['id'] is int)
            .toList();
        for (var i = 0; i < batch.length; i += 400) {
          final page = batch.skip(i).take(400);
          final rows = await tx.rawQuery(
            '''
            SELECT t.id,EXISTS(SELECT 1 FROM invoice_order_relations l
              WHERE l.${kind}_id=t.id) AS linked
            FROM $table t WHERE t.id IN (${List.filled(page.length, '?').join(',')})
          ''',
            [for (final row in page) row['id']],
          );
          final linked = {
            for (final row in rows) row['id']: row['linked'] == 1,
          };
          for (final file in page) {
            final id = file['id'];
            if (linked.containsKey(id)) {
              file['linked'] = linked[id];
            } else {
              file['status'] = 'removed';
            }
          }
        }
      }
      return result;
    }),
  );
}
