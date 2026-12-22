part of 'journal.dart';

const _episodes = 'assistant_episodes';
const _chunkBytes = 256 * 1024;
typedef _AgentSnapshot = ({
  String body,
  Map<String, int> sizes,
  Map<String, Uint8List> additions,
});

/// The SDK keeps the original messages of every episode. Leave its summaries
/// available to the model and hydrate the exact episode before native recall.
/// Chunks stay below Android's per-row CursorWindow capacity even for one
/// unusually long message. Split UTF-8 bytes and decode only after reassembly.
extension ChatEpisodes on ChatAgentStorage {
  _AgentSnapshot _detachEpisodes(ChatData snapshot) {
    final additions = <String, Uint8List>{};
    final sizes = <String, int>{};
    for (final episode in snapshot['history']['episodicMemories'] as List) {
      final id = episode['id'] as String;
      final messages = episode['messages'] as List;
      final size = _archived[id];
      if (size != null) {
        sizes[id] = size;
      } else if (messages.isNotEmpty) {
        final bytes = utf8.encode(jsonEncode(messages));
        sizes[id] = bytes.length;
        additions[id] = bytes;
      }
      episode['messages'] = const [];
    }
    if (sizes.isNotEmpty) snapshot['episodeBytes'] = sizes;
    return (body: jsonEncode(snapshot), sizes: sizes, additions: additions);
  }

  Future<void> _writeEpisodes(Transaction tx, _AgentSnapshot snapshot) async {
    if (_archived.isEmpty && snapshot.additions.isNotEmpty) {
      // A corrupt or legacy state can have abandoned chunks in this session.
      await tx.delete(_episodes, where: 'session=?', whereArgs: [sessionId]);
    }
    if (snapshot.additions.isEmpty) return;
    final batch = tx.batch();
    for (final MapEntry(:key, :value) in snapshot.additions.entries) {
      for (var i = 0; i < value.length; i += _chunkBytes) {
        batch.insert(_episodes, {
          'session': sessionId,
          'episode': key,
          'part': i ~/ _chunkBytes,
          'payload': Uint8List.sublistView(
            value,
            i,
            (i + _chunkBytes).clamp(0, value.length),
          ),
        });
      }
    }
    await batch.commit(noResult: true);
  }

  Future<void> restoreEpisode(core.AgentState state, String id) async {
    if (state.sessionId != sessionId) throw _stale;
    final size = _archived[id];
    if (size == null) return;
    final memory = state.history.episodicMemories
        .where((e) => e.id == id)
        .firstOrNull;
    if (memory == null || memory.messages.isNotEmpty) return;
    final rows = await history.run(
      (db) => db.query(
        _episodes,
        columns: ['part', 'payload'],
        where:
            'session=? AND episode=? AND EXISTS(SELECT 1 FROM ${ChatAgentStorage._table} WHERE ${ChatAgentStorage._matches})',
        whereArgs: [sessionId, id, ..._args],
        orderBy: 'part',
      ),
    );
    final bytes = BytesBuilder(copy: false);
    for (final (index, row) in rows.indexed) {
      if (row['part'] != index) return;
      bytes.add(row['payload'] as Uint8List);
    }
    if (bytes.length != size) return;
    try {
      final decoded = core.AgentMessageHistory.fromJson({
        'messages': jsonDecode(utf8.decode(bytes.takeBytes())),
      });
      if (ChatAgentStorage._validHistory(decoded)) {
        memory.messages = decoded.messages;
      }
    } catch (_) {
      // A missing or invalid episode is unavailable, never a partial recall.
    }
  }

  /// Older builds stored everything in one row. Also protect a large active
  /// turn for which context compression has not yet become possible.
  Future<ChatData> _readSnapshot(Database db) async {
    const table = ChatAgentStorage._table;
    const matches = ChatAgentStorage._matches;
    const length = 'length(CAST(snapshot AS BLOB))';
    final rows = await db.rawQuery(
      '''
      SELECT format,cursor,$length AS bytes,
        CASE WHEN $length<=? THEN snapshot END AS snapshot
      FROM $table WHERE $matches''',
      [_chunkBytes, ..._args],
    );
    if (rows.isEmpty) throw _stale;
    final row = rows.single;
    final size = row['bytes'] as int? ?? 0;
    if (size <= _chunkBytes) return row;
    final bytes = BytesBuilder(copy: false);
    for (var i = 0; i < size; i += _chunkBytes) {
      final part = await db.rawQuery(
        'SELECT substr(CAST(snapshot AS BLOB),?,?) AS data FROM $table WHERE $matches',
        [i + 1, _chunkBytes, ..._args],
      );
      if (part.isEmpty) throw _stale;
      bytes.add(part.single['data'] as Uint8List);
    }
    return {
      ...row,
      'snapshot': utf8.decode(bytes.takeBytes(), allowMalformed: true),
    };
  }
}
