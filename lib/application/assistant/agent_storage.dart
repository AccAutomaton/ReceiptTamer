part of 'journal.dart';

/// One replaceable native snapshot per ledger and context generation. The
/// timeline + journal remain authoritative, including inside a tool batch.
class ChatAgentStorage implements core.StateStorage {
  ChatAgentStorage._(this.history, ChatData row)
    : sessionId = '${row['ledger']}:${row['generation']}',
      _ledger = row['ledger'],
      _ledgerRevision = row['ledger_revision'],
      _generation = row['generation'],
      _revision = row['revision'],
      _cursor = row['tail'],
      _turn = row['turn_id'];

  final ChatHistory history;
  final String sessionId, _ledger;
  final int _generation, _ledgerRevision;
  int _revision, _cursor, _turn;
  bool _preferenceTurn = false;
  static const _legacy = 'receipt/1 dart_agent_core/3.0.0';
  static const _format = 'receipt/2 dart_agent_core/3.0.0';
  final _archived = <String, int>{};
  static const _table = 'assistant_runtime';
  static final _process = const Uuid().v4();
  static const _matches = '''id=1 AND generation=? AND revision=? AND
    (SELECT ledger FROM assistant_state)=?''';
  List<Object> get _args => [_generation, _revision, _ledger];

  static Future<ChatAgentStorage> open(ChatHistory history) => history.run((
    db,
  ) async {
    final row = (await db.rawQuery(
      '''SELECT ledger, generation, r.revision, s.revision AS ledger_revision,
      turn_id, COALESCE((SELECT MAX(id) FROM $_timeline),0) AS tail
      FROM $_table r JOIN assistant_state s ON r.id=s.id''',
    )).single;
    return ChatAgentStorage._(history, row);
  });

  ChatLedgerView ledgerView(core.AgentState state) =>
      ChatLedgerView._(_ledgerRevision, state);

  static Future<int> floor(DatabaseExecutor db) async => Sqflite.firstIntValue(
    await db.rawQuery("""SELECT MAX(floor_id, COALESCE(
      (SELECT MAX(id) FROM $_timeline WHERE kind='clear'),0)) FROM $_table"""),
  )!;

  static Future<void> invalidate(
    DatabaseExecutor db, {
    required int floor,
  }) async {
    await db.delete(_episodes);
    await db.rawUpdate(
      """UPDATE $_table SET generation=generation+1,
      floor_id=MAX(floor_id,?), revision=revision+1, snapshot=NULL, format=NULL,
      cursor=0, status='idle', owner=NULL, turn_id=0""",
      [floor],
    );
  }

  /// A different process can only report an interruption. A new model request
  /// requires a new user message, even if the last saved batch was incomplete.
  static Future<void> recover(ChatHistory history, Database db) async {
    await _retireRejectedTurns(db);
    const orphan = "status='running' AND (owner IS NULL OR owner<>?)";
    if ((await db.query(
      _table,
      columns: ['id'],
      where: orphan,
      whereArgs: [_process],
    )).isEmpty) {
      return;
    }
    await db.transaction((tx) async {
      final changed = await tx.rawUpdate(
        """UPDATE $_table SET status='interrupted',
          revision=revision+1, owner=NULL WHERE $orphan""",
        [_process],
      );
      if (changed == 1) {
        await history._insert(tx, 'error', '处理已中断，已保留完成的操作', const {});
      }
    });
  }

  // Older builds committed the prompt and read receipts before the request
  // boundary rejected a credential. Identify those failures even when the
  // user has replaced the key. Keep unrelated turns and committed writes.
  static Future<void> _retireRejectedTurns(Database db) async {
    final rejected = await db.rawQuery(
      """
      SELECT failed.id AS last_id,
        (SELECT MAX(id) FROM $_timeline
         WHERE id < failed.id AND kind='user') AS first_id
      FROM $_timeline failed
      WHERE failed.kind='error' AND failed.body=? ORDER BY failed.id
    """,
      ['请从内容中移除 API Key 后再发送'],
    );
    if (rejected.isEmpty) return;
    await db.transaction((tx) async {
      for (final row in rejected) {
        final first = row['first_id'] ?? row['last_id'];
        final last = row['last_id'];
        await tx.update(
          _timeline,
          {'body': '已移除可能包含 API Key 的内容', 'data': '{"blocked":true}'},
          where: "id BETWEEN ? AND ? AND kind IN ('user','error')",
          whereArgs: [first, last],
        );
        await tx.update(
          _timeline,
          {'kind': 'error', 'body': '已移除相关查询结果', 'data': '{"blocked":true}'},
          where: "id BETWEEN ? AND ? AND kind='tool' AND batch IS NULL",
          whereArgs: [first, last],
        );
        await tx.delete(_preferences, where: 'source=?', whereArgs: [first]);
      }
      await tx.update(
        _timeline,
        {'data': '{}'},
        where: "kind='summary' AND id>=?",
        whereArgs: [rejected.first['first_id'] ?? rejected.first['last_id']],
      );
      await invalidate(tx, floor: await floor(tx));
    });
  }

  @override
  Future<bool> exist(String sessionId) async {
    if (sessionId != this.sessionId) return false;
    return history.run(
      (db) async => (await db.query(
        _table,
        columns: ['id'],
        where:
            "$_matches AND format IN (?,?) AND cursor=? AND snapshot IS NOT NULL AND status='complete'",
        whereArgs: [..._args, _format, _legacy, _cursor],
      )).isNotEmpty,
    );
  }

  @override
  Future<void> delete(String sessionId) async {
    if (sessionId != this.sessionId) return;
    final deleted = await history.run(
      (db) => db.transaction((tx) async {
        final count = await tx.rawUpdate(
          'UPDATE $_table SET revision=revision+1, format=NULL, snapshot=NULL, cursor=0 WHERE $_matches',
          _args,
        );
        if (count != 1) return false;
        await tx.delete(_episodes);
        return true;
      }),
    );
    if (deleted) {
      _revision++;
      _archived.clear();
    }
  }

  @override
  Future<core.AgentState> loadOrCreate(
    String sessionId,
    ChatData? initialMetadata, {
    bool deferEpisodes = false,
  }) async {
    if (sessionId != this.sessionId) throw _stale;
    _archived.clear();
    final row = await history.run(_readSnapshot);
    final cursor = row['cursor'] as int;
    if ((row['format'] == _format || row['format'] == _legacy) &&
        cursor <= _cursor &&
        cursor > 0 &&
        row['snapshot'] is String) {
      try {
        final data = jsonDecode(row['snapshot'] as String) as ChatData;
        final restored = core.AgentState.fromJson(data);
        if (restored.sessionId == sessionId &&
            !restored.isRunning &&
            _validHistory(restored.history)) {
          if (cursor < _cursor) {
            // A crash may leave a valid prefix + committed receipts, including
            // tools from a batch that never returned a full model message.
            final later = await history.run(
              (db) => db.query(
                _timeline,
                where: 'id>? AND id<=?',
                whereArgs: [cursor, _cursor],
                orderBy: 'id',
              ),
            );
            for (final row in later) {
              final entry = ChatEntry.fromRow(row);
              if (entry.boundary ||
                  entry.isPreference ||
                  restored.metadata['preferenceTurn'] == _turn) {
                throw const FormatException();
              }
              final message = entry.toModelInput(
                initialMetadata?['model'] as String? ?? 'ReceiptTamer',
              );
              if (message != null) restored.history.messages.add(message);
            }
            restored.plan = null;
          }
          if (restored.metadata['model'] != initialMetadata?['model']) {
            restored.metadata.remove('promptTokens');
            restored.plan = null;
            restored.activeSkills = null;
            restored.usages.clear();
          }
          restored.metadata.addAll(initialMetadata ?? {});
          if (data['episodeBytes'] case Map sizes) {
            _archived.addAll(sizes.cast<String, int>());
            if (!deferEpisodes) {
              for (final memory in restored.history.episodicMemories) {
                await restoreEpisode(restored, memory.id);
              }
            }
          }
          return restored;
        }
      } catch (_) {
        // A corrupt or incompatible cache must not make ledger receipts unusable.
      }
    }
    _archived.clear();
    final state = core.AgentState(
      sessionId: sessionId,
      metadata: {...?initialMetadata},
    );
    final entries = await history.context();
    final managed = entries
        .where((e) => e.isPreference)
        .map((e) => e.data['source'])
        .whereType<int>()
        .toSet();
    var managing = false;
    for (final entry in entries) {
      if (entry.kind == 'user') managing = managed.contains(entry.id);
      if (entry.isPreference || managing && !entry.isTool) continue;
      final message = entry.toModelInput(
        initialMetadata?['model'] as String? ?? 'ReceiptTamer',
      );
      if (message != null) state.history.messages.add(message);
    }
    return state;
  }

  static bool _validHistory(core.AgentMessageHistory history) {
    for (final group in [
      history.messages,
      for (final memory in history.episodicMemories) memory.messages,
    ]) {
      List<String>? pending;
      for (final message in group) {
        if (message is core.FunctionExecutionResultMessage) {
          if (pending == null ||
              pending.length != message.results.length ||
              !message.results.indexed.every(
                (pair) => pending![pair.$1] == pair.$2.id,
              )) {
            return false;
          }
          pending = null;
        } else if (pending != null) {
          return false;
        } else if (message is core.ModelMessage &&
            message.functionCalls.isNotEmpty) {
          pending = message.functionCalls.map((call) => call.id).toList();
        }
      }
      if (pending != null) return false;
    }
    return true;
  }

  /// Claim the turn and its text/files in the same transaction. Late owners
  /// cannot advance either the message cursor or the snapshot revision.
  Future<ChatEntry> append(
    String kind,
    String body,
    ChatData data, {
    String? status,
  }) async {
    final starting = kind == 'user';
    final result = await history.run(
      (db) => db.transaction((tx) async {
        final rows = await tx.query(
          _table,
          columns: ['turn_id', 'status'],
          where: '$_matches AND COALESCE((SELECT MAX(id) FROM $_timeline),0)=?',
          whereArgs: [..._args, _cursor],
        );
        if (rows.isEmpty ||
            (!starting &&
                (rows.single['turn_id'] != _turn ||
                    rows.single['status'] != 'running'))) {
          throw _stale;
        }
        final entry = await history._insert(tx, kind, body, data);
        await tx.update(_table, {
          'revision': _revision + 1,
          'turn_id': starting ? entry.id : _turn,
          'owner': starting ? _process : null,
          'status': status ?? (starting ? 'running' : 'complete'),
        });
        return entry;
      }),
    );
    _revision++;
    if (starting) _turn = result.id;
    observe(result);
    return result;
  }

  void observe(ChatEntry entry) {
    if (entry.id > _cursor) _cursor = entry.id;
    if (entry.isPreference) _preferenceTurn = true;
  }

  Future<bool> isCurrent() => history.run((db) async {
    final rows = await db.query(
      _table,
      columns: ['id'],
      where: "$_matches AND owner=? AND status='running' AND turn_id=?",
      whereArgs: [..._args, _process, _turn],
    );
    return rows.isNotEmpty;
  });

  _AgentSnapshot _encode(core.AgentState state) {
    if (state.sessionId != sessionId) throw _stale;
    final snapshot = state.toJson()
      ..['isRunning'] = false
      ..['systemReminders'] = <String, String>{}
      ..['systemPromptHistory'] = []
      ..['toolsHistory'] = []
      ..['currentLoopUsages'] = []
      ..['lastError'] = null;
    // A preference is supplied through systemReminders only. Do not turn
    // the command, recall tool output or echo into a second durable rule.
    // Keep any actual ledger operations in the same mixed turn paired.
    if (_preferenceTurn) {
      final messages = state.history.messages;
      final start = messages.lastIndexWhere(
        (m) => m is core.UserMessage && m.metadata?['entry'] == _turn,
      );
      if (start < 0) throw _stale;
      final filtered = <core.LLMMessage>[
        ...messages.take(start),
        core.UserMessage.text(
          '本轮涉及偏好管理。当前有效的偏好以系统提醒为准。',
          metadata: {'entry': _turn},
        ),
      ];
      for (final message in messages.skip(start + 1)) {
        if (message is core.ModelMessage) {
          final calls = message.functionCalls
              .where((c) => !preferenceTools.contains(c.name))
              .toList();
          if (calls.isNotEmpty) {
            filtered.add(
              core.ModelMessage(model: message.model, functionCalls: calls),
            );
          }
        } else if (message is core.FunctionExecutionResultMessage) {
          final results = message.results
              .where((r) => !preferenceTools.contains(r.name))
              .toList();
          if (results.isNotEmpty) {
            filtered.add(core.FunctionExecutionResultMessage(results: results));
          }
        }
      }
      filtered.add(
        core.ModelMessage(
          model: state.metadata['model'] ?? 'ReceiptTamer',
          textOutput: '已结束该轮操作。',
        ),
      );
      snapshot['metadata'] = {...state.metadata, 'preferenceTurn': _turn};
      snapshot['plan'] = null;
      snapshot['history']['messages'] = filtered
          .map((m) => m.toJson())
          .toList();
    }
    // The detailed cost log lives with the connection, not in chat state.
    final usage = snapshot['usages'] as List;
    if (usage.length > 32) {
      snapshot['usages'] = usage.sublist(usage.length - 32);
    }
    history.checkContent?.call(snapshot);
    return _detachEpisodes(snapshot);
  }

  /// Only publish the marker if the matching episode and cursor are durable.
  Future<ChatEntry?> commitCompression(
    core.AgentState state,
    int through,
  ) async {
    final encoded = _encode(state);
    final memory = state.history.episodicMemories.last;
    try {
      final marker = await history.run(
        (db) => db.transaction((tx) async {
          if (through < await floor(tx) || through >= _turn) throw _stale;
          final rows = await tx.query(
            _table,
            columns: ['id'],
            where: """$_matches AND turn_id=? AND status='running'
              AND COALESCE((SELECT MAX(id) FROM $_timeline),0)=?""",
            whereArgs: [..._args, _turn, _cursor],
          );
          if (rows.isEmpty) throw _stale;
          await _writeEpisodes(tx, encoded);
          final entry = await history._insert(tx, 'summary', '上下文已自动压缩', {
            'through': through,
            'summary': memory.summary,
            'episode': memory.id,
          });
          await tx.update(_table, {
            'snapshot': encoded.body,
            'format': _format,
            'cursor': entry.id,
            'revision': _revision + 1,
          });
          return entry;
        }),
      );
      _archived.addAll(encoded.sizes);
      _revision++;
      observe(marker);
      return marker;
    } on DatabaseException {
      return null;
    }
  }

  @override
  Future<void> save(core.AgentState state) async {
    final encoded = _encode(state);
    await history.run(
      (db) => db.transaction((tx) async {
        final changed = await tx.update(
          _table,
          {
            'snapshot': encoded.body,
            'format': _format,
            'cursor': _cursor,
            'revision': _revision + 1,
          },
          where: """$_matches AND turn_id=? AND status IN ('running','complete')
              AND COALESCE((SELECT MAX(id) FROM $_timeline),0)=?""",
          whereArgs: [..._args, _turn, _cursor],
        );
        if (changed != 1) throw _stale;
        await _writeEpisodes(tx, encoded);
      }),
    );
    _archived.addAll(encoded.sizes);
    _revision++;
  }

  Future<void> checkpoint(core.AgentState state) async {
    try {
      await save(state);
    } on JournalConflict {
      rethrow;
    } catch (_) {
      // Keep the preceding cursor. On re-entry the timeline will win.
    }
  }
}

/// Per-record versions live only in this context's native state, never in
/// model arguments. Preserve the previous evidence for the whole turn. If a
/// user changed a candidate while deciding, a fresh read can inform their
/// next decision but cannot silently authorize the changed amount this turn.
class ChatLedgerView {
  ChatLedgerView._(this._start, core.AgentState state) {
    final saved = state.metadata[_key];
    if (saved is Map) {
      for (final entry in saved.entries) {
        if (entry.key is String && entry.value is int) {
          _prior[entry.key] = entry.value;
        }
      }
    }
    state.metadata[_key] = _latest = {..._prior};
  }

  static const _key = 'ledgerReads';
  final int _start;
  final _prior = <String, int>{};
  late final Map<String, int> _latest;

  void observe(ChatEntry entry) {
    final result = entry.data['result'];
    if (result is! ChatData || result['error'] != null) return;
    // File status alone does not show the amount or the current parties.
    if (entry.data['tool'] == 'list_attachments') return;
    void remember(ChatData record) {
      if (record['id'] case int id) {
        if (record['kind'] == 'order') _latest['o$id'] = _start;
        if (record['kind'] == 'invoice') _latest['i$id'] = _start;
      }
    }

    remember(result);
    for (final row
        in (result['records'] as List? ?? const []).whereType<ChatData>()) {
      remember(row);
    }
    if (result['invoice_id'] case int id) _latest['i$id'] = _start;
    for (final id
        in (result['order_ids'] as List? ?? const []).whereType<int>()) {
      _latest['o$id'] = _start;
    }
  }

  void verify(Map<String, int> manual) {
    for (final entry in manual.entries) {
      final key = entry.key;
      if (entry.value > (_prior[key] ?? _start)) {
        final kind = key.startsWith('i') ? '发票' : '订单';
        throw JournalConflict('$kind #${key.substring(1)} 已有手工变动，请重新核对后确认');
      }
    }
  }
}

extension ChatModelInput on ChatEntry {
  /// Legacy tool receipts have no provider call ID. Rebuild as facts instead
  /// of fabricating a runnable call, including after a partial batch rewind.
  core.LLMMessage? toModelInput(String model) {
    if (data['blocked'] == true) return null;
    final meta = {'entry': id};
    String clip(String text, int max) =>
        text.length <= max ? text : '${text.substring(0, max)}…';
    if (kind == 'user' && data['rewound'] != true) {
      final limit = (18000 ~/ (files.isEmpty ? 1 : files.length)).clamp(
        120,
        6000,
      );
      final text = [
        '[${DateFormatter.formatStorage(time)}] $body',
        for (final file in files)
          jsonEncode(
            {
              ...file,
              'text': clip(file['text'] as String? ?? '', limit),
              if ((file['text'] as String? ?? '').length > limit)
                'text_truncated': true,
            }..remove('hash'),
          ),
      ].join('\n');
      return core.UserMessage.text(text, metadata: meta);
    }
    final text = switch (kind) {
      'user' => [
        '该轮已回滚并结束。保留的操作以工具记录为准，未经新指令不要重做。以下为历史附件索引。',
        for (final file in files)
          jsonEncode({'file_id': file['file_id'], 'name': file['name']}),
      ].join('\n'),
      'assistant' => body,
      'summary' => '之前的对话摘要\n${data['summary']}',
      'tool' => '历史操作记录 $body\n${clip(jsonEncode(data), 6500)}',
      'error' => '上轮已结束，未完成的步骤需用户明确要求继续。已提交结果以账本为准。',
      _ => null,
    };
    return text == null
        ? null
        : core.ModelMessage(model: model, textOutput: text, metadata: meta);
  }
}
