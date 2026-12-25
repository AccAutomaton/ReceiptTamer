part of 'journal.dart';

const _timeline = 'assistant_timeline';
typedef ChatData = Map<String, dynamic>;
typedef ChatRewindPreview = ({int count, int lastId, List<String> writes});

class ChatEntry {
  static const archivedChangeKind = 'archived_change';

  const ChatEntry(
    this.id,
    this.time,
    this.kind,
    this.body,
    this.data, [
    this.batch,
  ]);

  final int id;
  final DateTime time;
  final String kind, body;
  final ChatData data;
  final String? batch;
  bool get isTool => kind == 'tool' || kind == archivedChangeKind;
  bool get isPreference => isTool && preferenceTools.contains(data['tool']);
  // Only the transaction that commits a ledger change can attach a batch.
  bool get hasRollbackPoint => kind == 'tool' && batch?.isNotEmpty == true;
  bool get hasLedgerChange => kind == archivedChangeKind || hasRollbackPoint;
  bool get boundary => kind == 'clear' || kind == 'summary';
  Iterable<ChatData> get files =>
      (data['files'] as List? ?? const []).cast<ChatData>();

  factory ChatEntry.fromRow(Map<String, Object?> row) => ChatEntry(
    row['id'] as int,
    DateTime.fromMillisecondsSinceEpoch(row['at_ms'] as int),
    row['kind'] as String,
    row['body'] as String,
    jsonDecode(row['data'] as String) as ChatData,
    row['batch'] as String?,
  );
}

/// Each successful mutation publishes its tool message in the same transaction.
/// The timeline is local to the ledger, including when restoring an older ZIP.
class ChatHistory {
  ChatHistory(this.journal, {this.checkContent})
    : generation = LedgerCoordinator.generation;
  final AssistantJournal journal;
  final int generation;
  final void Function(Object?)? checkContent;

  ChatHistory forTurn(void Function(Object?) check) =>
      ChatHistory(journal, checkContent: check);

  Future<Directory> attachmentFolder() => run((db) async {
    final ledger = await AssistantSchema.identity(db);
    final folder = Directory(
      p.join(_archive(await journal._root).path, 'chat', ledger),
    );
    return folder.create(recursive: true);
  });
  Future<T> run<T>(Future<T> Function(Database) work) => LedgerCoordinator.run(
    () async => work(await journal._db),
    generation: generation,
  );

  static const pageSize = 30;

  /// Retire rollback points without rewriting the tool snapshots or treating
  /// failed calls and read-only tools as committed changes.
  static Future<Set<String>> archiveChanges(Transaction tx) async {
    final originals = await _journalOriginals(tx);
    await tx.update(_timeline, {
      'kind': ChatEntry.archivedChangeKind,
      'batch': null,
    }, where: "kind='tool' AND batch IS NOT NULL AND batch<>''");
    await tx.delete('assistant_replay_basis');
    await tx.delete('assistant_replay_pending');
    await tx.delete(_table);
    await tx.delete('assistant_pending_links');
    return originals;
  }

  /// Only run after a verified replacement or a committed, non-empty merge.
  /// File cleanup may be retried later and cannot change the restore result.
  static Future<void> pruneAfterRestore(
    Database db,
    Directory root, {
    required bool replaced,
    Set<String> released = const {},
  }) async {
    try {
      if (replaced) {
        final history = ChatHistory(
          AssistantJournal(database: db, directory: root),
        );
        await history._pruneAttachments(db);
      } else {
        await ReceiptMedia.reclaim(db, released, directory: root);
      }
      await _pruneJournalCopies(db, root, replaced: replaced);
    } catch (_) {
      // Storage may be temporarily unavailable. Keep uncertain files.
    }
  }

  /// A transient presentation-only history may not have a persistent ledger.
  Future<ChatAgentStorage?> agentStorage() => ChatAgentStorage.open(this);

  /// IDs keep the cursor stable when new messages arrive during scrolling.
  Future<List<ChatEntry>> load({int? before, DateTime? day}) => run((db) async {
    if (before == null && day == null) {
      await ChatAgentStorage.recover(this, db);
      await _QueryPages.migrate(db);
    }
    final conditions = <String>[];
    final args = <int>[];
    if (before != null) {
      conditions.add('id < ?');
      args.add(before);
    }
    if (day != null) {
      conditions.add('at_ms >= ? AND at_ms < ?');
      args.add(DateTime(day.year, day.month, day.day).millisecondsSinceEpoch);
      args.add(
        DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch,
      );
    }
    final rows = await db.query(
      _timeline,
      where: conditions.isEmpty ? null : conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'id DESC',
      limit: pageSize,
    );
    if (before == null && day == null) await _pruneAttachments(db);
    return rows.reversed.map(ChatEntry.fromRow).toList();
  });

  Future<List<DateTime>> days() => run((db) async {
    final rows = await db.rawQuery('''
      SELECT DISTINCT date(at_ms / 1000, 'unixepoch', 'localtime') AS day
      FROM $_timeline ORDER BY day
    ''');
    return [for (final row in rows) DateTime.parse(row['day'] as String)];
  });

  Future<DateTime?> lastConversationTime() => run((db) async {
    final rows = await db.query(
      _timeline,
      columns: ['at_ms'],
      where: "kind NOT IN ('clear', 'summary')",
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : DateTime.fromMillisecondsSinceEpoch(rows.single['at_ms'] as int);
  });

  /// A summary can leave recent turns whose IDs precede the summary row.
  Future<List<ChatEntry>> context() => run((db) async {
    final floor = await ChatAgentStorage.floor(db);
    final boundaries = await db.query(
      _timeline,
      where: "kind='summary' AND id>?",
      whereArgs: [floor],
      orderBy: 'id DESC',
      limit: 1,
    );
    final boundary = boundaries.isEmpty
        ? null
        : ChatEntry.fromRow(boundaries.single);
    final through = boundary?.data['through'];
    final summary =
        through is int &&
            through >= floor &&
            through < boundary!.id &&
            boundary.data['summary'] is String
        ? boundary
        : null;
    final rows = await db.query(
      _timeline,
      where: "id > ? AND kind NOT IN ('clear', 'summary')",
      whereArgs: [summary == null ? floor : through],
      orderBy: 'id',
    );
    return [?summary, ...rows.map(ChatEntry.fromRow)];
  });

  /// A ledger detail may reference the chat attachment that created it only
  /// while the originating message remains in the current context.
  static Future<String?> sourceFile(
    DatabaseExecutor tx,
    bool bill,
    int id,
  ) async {
    final floor = await ChatAgentStorage.floor(tx);
    // Receipts use jsonEncode. Narrow down the candidates in SQLite, then
    // compare the actual integer (1 and 10 share a prefix). No JSON1 required.
    final tool = bill ? 'add_invoice' : 'add_order';
    final rows = await tx.query(
      _timeline,
      columns: ['id', 'data'],
      where:
          "kind='tool' AND batch IS NOT NULL AND id>? "
          "AND instr(data,?)>0 AND instr(data,?)>0",
      whereArgs: [floor, '"tool":"$tool"', '"id":$id'],
      orderBy: 'id DESC',
    );
    for (final row in rows) {
      final data = jsonDecode(row['data'] as String);
      if (data['tool'] != tool || data['result']?['id'] != id) continue;
      final file = data['args']?['file_id'];
      if (file is! String || !Uuid.isValidUUID(fromString: file)) return null;
      final source = await tx.query(
        _timeline,
        columns: ['id'],
        where: "kind='user' AND id>? AND id<? AND instr(data,?)>0",
        whereArgs: [floor, row['id'], '"file_id":"$file"'],
        limit: 1,
      );
      return source.isEmpty ? null : file;
    }
    return null;
  }

  /// A summary can reference an older file. Resolve it only on demand.
  Future<ChatData?> attachment(String id) => run((db) async {
    if (!Uuid.isValidUUID(fromString: id)) return null;
    final rows = await db.query(
      _timeline,
      columns: ['data'],
      where: "kind = 'user' AND id > ? AND instr(data, ?) > 0",
      whereArgs: [await ChatAgentStorage.floor(db), '"file_id":"$id"'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final data = jsonDecode(rows.single['data'] as String) as ChatData;
    return (data['files'] as List)
        .cast<ChatData>()
        .where((f) => f['file_id'] == id)
        .firstOrNull;
  });

  Future<ChatRewindPreview> previewRewind(int from) => run((db) async {
    final summary = (await db.rawQuery(
      'SELECT COUNT(*) AS n, MAX(id) AS last FROM $_timeline WHERE id >= ?',
      [from],
    )).single;
    if (summary['last'] == null) throw _stale;
    final writes = await db.query(
      _timeline,
      columns: ['body'],
      where: 'id >= ? AND batch IS NOT NULL',
      whereArgs: [from],
      orderBy: 'id',
    );
    return (
      count: summary['n'] as int,
      lastId: summary['last'] as int,
      writes: [for (final row in writes) row['body'] as String],
    );
  });

  // Only generated copies live here. Ledger originals have their own lifecycle.
  // A crash between preparing a file and committing a message can leave a copy.
  Future<void> _pruneAttachments(Database db) async {
    try {
      final archive = _archive(await journal._root);
      final root = Directory(p.join(archive.path, 'chat'));
      for (final dir in [archive, root]) {
        if (await FileSystemEntity.type(dir.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          return;
        }
      }
      final ledger = await AssistantSchema.identity(db);
      final generated = RegExp(
        '^[a-f0-9-]{36}\\.(${AssistantAttachment.storedExtensions.join('|')})\$',
      );
      await for (final dir in root.list(followLinks: false)) {
        if (dir is! Directory ||
            !Uuid.isValidUUID(fromString: p.basename(dir.path))) {
          continue;
        }
        final active = p.basename(dir.path) == ledger;
        final copies = await dir
            .list(followLinks: false)
            .where(
              (file) =>
                  file is File && generated.hasMatch(p.basename(file.path)),
            )
            .toList();
        if (copies.isNotEmpty) {
          final keep = active
              ? await _attachmentNames(db, copies)
              : const <String>{};
          for (final file in copies) {
            if (!keep.contains(p.basename(file.path))) await file.delete();
          }
        }
        if (!active && await dir.list().isEmpty) await dir.delete();
      }
    } catch (_) {
      // Best effort after commit. A later load retries interrupted cleanup.
    }
  }

  // Never decide attachment ownership from a partially loaded timeline.
  Future<Set<String>> _attachmentNames(
    Database db,
    List<FileSystemEntity> copies,
  ) async {
    try {
      final rows = await db.rawQuery('''
        SELECT json_extract(f.value, '\$.file_id') || json_extract(f.value, '\$.ext') AS name
        FROM $_timeline AS message, json_each(message.data, '\$.files') AS f
        WHERE message.kind = 'user'
      ''');
      return {for (final row in rows) row['name'] as String};
    } on DatabaseException {
      // Android SQLite builds without JSON1 can check each name in place.
      final keep = <String>{};
      for (final file in copies) {
        final id = p.basenameWithoutExtension(file.path);
        final rows = await db.query(
          _timeline,
          columns: ['id'],
          where: "kind='user' AND instr(data, ?) > 0",
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isNotEmpty) keep.add(p.basename(file.path));
      }
      return keep;
    }
  }

  Future<ChatEntry> _insert(
    DatabaseExecutor tx,
    String kind,
    String body,
    ChatData data, {
    String? batch,
  }) async {
    checkContent?.call([body, data]);
    final now = journal._now();
    final id = await tx.insert(_timeline, {
      'kind': kind,
      'body': body,
      'at_ms': now.millisecondsSinceEpoch,
      'batch': batch,
      'data': jsonEncode(data),
    });
    return ChatEntry(id, now, kind, body, data, batch);
  }

  Future<ChatEntry> append(
    String kind,
    String body, [
    ChatData data = const {},
  ]) => run((db) async {
    final rows = kind == 'tool' ? _QueryPages.records(data) : null;
    if (rows != null) {
      checkContent?.call(data);
      return db.transaction((tx) async {
        final entry = await _insert(
          tx,
          kind,
          body,
          _QueryPages.preview(data, rows),
        );
        await _QueryPages.write(tx, entry.id, rows);
        return entry;
      });
    }
    if (kind != 'clear') return _insert(db, kind, body, data);
    return db.transaction((tx) async {
      final marker = await _insert(tx, kind, body, data);
      await ChatAgentStorage.invalidate(tx, floor: marker.id);
      return marker;
    });
  });

  Future<ChatData> querySnapshot(ChatEntry entry) => run((db) async {
    final result = entry.data['result'] as ChatData;
    final records = <ChatData>[];
    await _QueryPages.visit(db, entry.id, result['count'], records.addAll);
    return {...result, 'records': records}..remove('next_offset');
  });

  Future<ChatEntry> _receipt(
    Transaction tx,
    String tool,
    ChatData args,
    String batch,
    String text,
    ChatData result,
  ) => _insert(tx, 'tool', text, {
    'tool': tool,
    'args': args,
    'result': result,
  }, batch: batch);

  Future<ChatEntry> create(
    IntakeDraft draft,
    String tool,
    ChatData args,
    int turn,
    bool Function() cancelled,
  ) => run((db) async {
    final plan = JournalPlan(
      snapshot: await LedgerSnapshot.read(db),
      branch: 'harness',
      turn: turn,
      drafts: [draft],
      selected: {},
    );
    late ChatEntry receipt;
    await journal._commit(
      plan,
      cancelled: cancelled,
      onInsert: (tx, id) async {
        final bill = draft.isInvoice;
        final result = {
          'id': id,
          'kind': bill ? 'invoice' : 'order',
          'name': draft.name,
          'amount_cents': draft.amountCents,
          'number': draft.number,
          'date': DateFormatter.formatStorage(draft.date!),
        };
        if (!bill &&
            (draft.deliveryCents != null || draft.billableCents != null)) {
          await tx.insert('assistant_order_basis', {
            'order_id': id,
            'delivery': draft.deliveryCents,
            'billable': draft.billableCents,
            'manual': (await _versions(tx, ['o$id']))['o$id'],
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        receipt = await _receipt(
          tx,
          tool,
          args,
          plan.batch,
          '已添加${bill ? '发票' : '订单'} #$id · ${draft.name} ¥${(draft.amountCents! / 100).toStringAsFixed(2)}',
          result,
        );
      },
    );
    return receipt;
  });

  Future<ChatEntry> change(
    String tool,
    ChatData args,
    int turn,
    bool Function() cancelled,
    Future<(String, ChatData)> Function(
      Transaction,
      Future<void> Function(String, ChatData, List<String>),
    )
    apply, {
    ChatLedgerView? ledgerView,
  }) => run((db) async {
    final batch = const Uuid().v4();
    final receipt = await db.transaction((tx) async {
      if (cancelled()) throw _stale;
      await tx.update('assistant_state', {'applying': 1});
      Future<void> record(
        String kind,
        ChatData payload,
        List<String> refs,
      ) async {
        final stamp = await _versions(tx, refs);
        // The existing undo stamp is read under the same transaction.
        // A conflict rolls back every row in this tool call together.
        ledgerView?.verify(stamp);
        await tx.insert(_table, {
          'op': const Uuid().v4(),
          'batch': batch,
          'branch': 'harness',
          'turn': turn,
          'kind': kind,
          'payload': jsonEncode(payload),
          'stamp': jsonEncode(stamp),
          'at_ms': journal._now().millisecondsSinceEpoch,
        });
      }

      final (text, result) = await apply(tx, record);
      if (cancelled()) throw _stale;
      await tx.update('assistant_state', {'applying': 0});
      return _receipt(tx, tool, args, batch, text, result);
    });
    LedgerCoordinator.didChange();
    return receipt;
  });

  Future<ChatEntry> relate(
    ChatData args,
    int turn,
    bool Function() cancelled, {
    required bool unlink,
    ChatLedgerView? ledgerView,
  }) {
    final invoice = args['invoice_id'] as int;
    final orders = (args['order_ids'] as List).cast<int>();
    if (orders.isEmpty || orders.toSet().length != orders.length) {
      throw const JournalConflict('请提供不重复的订单编号');
    }
    return change(
      unlink ? 'unlink_orders' : 'link_orders',
      args,
      turn,
      cancelled,
      (tx, record) async {
        final bills = await tx.query(
          'invoices',
          where: 'id=?',
          whereArgs: [invoice],
        );
        if (bills.isEmpty) throw const JournalConflict('发票不存在');
        final bill = Invoice.fromJson(bills.single);
        final names = <String>[];
        final amounts = <int>[];
        final times = <String, ChatData>{};
        int cents = 0;
        for (final id in orders) {
          final matches = await tx.query(
            'orders',
            where: 'id=?',
            whereArgs: [id],
          );
          if (matches.isEmpty) throw JournalConflict('订单 #$id 不存在');
          final order = Order.fromJson(matches.single);
          names.add(order.shopName);
          amounts.add((order.amount * 100).round());
          if (orders.length > 1) {
            final when = {
              if (order.orderDate?.isNotEmpty == true) 'date': order.orderDate,
              if (order.mealTime?.isNotEmpty == true) 'meal': order.mealTime,
            };
            if (when.isNotEmpty) times['$id'] = when;
          }
          cents += amounts.last;
          if (unlink) {
            if (await tx.delete(
                  _links,
                  where: 'invoice_id=? AND order_id=?',
                  whereArgs: [invoice, id],
                ) !=
                1) {
              throw JournalConflict('订单 #$id 未关联这张票');
            }
          } else {
            if (await _has(tx, 'order_id', id)) {
              throw JournalConflict('订单 #$id 已有关联，请先查明');
            }
            await tx.insert(_links, {'invoice_id': invoice, 'order_id': id});
          }
          await record(
            unlink ? 'unlink' : 'link',
            {'invoice': invoice, 'order': id},
            ['i$invoice', 'o$id'],
          );
        }
        final result = {
          'invoice_id': invoice,
          'order_ids': orders,
          'names': names,
          'order_cents': amounts,
          if (times.isNotEmpty) 'order_times': times,
          'seller_name': bill.sellerName,
          'paid_cents': cents,
          'invoice_cents': (bill.totalAmount * 100).round(),
        };
        return (
          '发票 #$invoice 已${unlink ? '解除关联' : '关联'} ${orders.length} 笔订单',
          result,
        );
      },
      ledgerView: ledgerView,
    );
  }

  Future<ChatEntry> edit(
    ChatData args,
    ChatData fields,
    int turn,
    bool Function() cancelled, {
    ChatLedgerView? ledgerView,
  }) {
    final bill = args['kind'] == 'invoice', id = args['id'] as int;
    final table = bill ? 'invoices' : 'orders';
    return change('edit_record', args, turn, cancelled, (tx, record) async {
      final rows = await tx.query(table, where: 'id=?', whereArgs: [id]);
      if (rows.isEmpty || fields.isEmpty) {
        throw const JournalConflict('记录不存在或未指定修改字段');
      }
      final before = rows.single;
      final after = {
        ...before,
        ...fields,
        'updated_at': journal._now().toIso8601String(),
      };
      final basis = !bill && fields.containsKey('amount')
          ? await tx.query(
              'assistant_order_basis',
              where: 'order_id=?',
              whereArgs: [id],
            )
          : null;
      if (basis != null) {
        await tx.delete(
          'assistant_order_basis',
          where: 'order_id=?',
          whereArgs: [id],
        );
      }
      await tx.update(table, after, where: 'id=?', whereArgs: [id]);
      final edits = _EditedReferences()..remember(table, id, before, after);
      await edits.verify(tx);
      final label = '已修改${bill ? '发票' : '订单'} #$id';
      await record(
        'edit',
        {
          'table': table,
          'id': id,
          'label': label,
          'before': before,
          'after': after,
          if (basis != null) 'basis': basis.firstOrNull,
        },
        ['${bill ? 'i' : 'o'}$id'],
      );
      return (
        label,
        {
          'kind': args['kind'],
          'id': id,
          'changes': {
            for (final k in fields.keys) k: [before[k], after[k]],
          },
        },
      );
    }, ledgerView: ledgerView);
  }

  /// Roll back *including* the selected call. Check the exact visible suffix,
  /// so a concurrent reply or an expired receipt can never be silently lost.
  Future<void> rewind(ChatEntry point, int lastId) => run((db) async {
    if (!point.hasRollbackPoint) throw const JournalConflict('此操作无法回滚');
    final tail = await db.query(
      _timeline,
      columns: ['id', 'kind', 'batch'],
      where: 'id>=?',
      whereArgs: [point.id],
      orderBy: 'id',
    );
    if (tail.isEmpty ||
        tail.first['id'] != point.id ||
        tail.first['kind'] != 'tool' ||
        tail.first['batch'] != point.batch ||
        tail.last['id'] != lastId) {
      throw _stale;
    }
    final batches = tail.map((e) => e['batch']).whereType<String>().toSet();
    final changes = (await journal.history())
        .where((e) => batches.contains(e.batch) && e.active)
        .toList();
    if (changes.map((e) => e.batch).toSet().length != batches.length) {
      throw const JournalConflict('部分操作已超过 30 天或不可用，未回滚');
    }

    final turn = changes.firstWhere((e) => e.batch == point.batch).turn;
    Future<void> truncate(Transaction tx) async {
      final floor = await ChatAgentStorage.floor(tx);
      if (await tx.delete(_timeline, where: 'id>=?', whereArgs: [point.id]) !=
          tail.length) {
        throw _stale;
      }
      await ChatAgentStorage.invalidate(tx, floor: floor);
      await tx.delete(
        'assistant_preferences',
        where: 'changed>=?',
        whereArgs: [point.id],
      );
      // Preserve the visible request and its attachments, but retire the
      // instruction atomically so a later question cannot replay this write.
      final rows = await tx.query(
        _timeline,
        columns: ['data'],
        where: "id=? AND kind='user'",
        whereArgs: [turn],
      );
      if (rows.isNotEmpty) {
        final data = jsonDecode(rows.single['data'] as String) as ChatData;
        data['rewound'] = true;
        await tx.update(
          _timeline,
          {'data': jsonEncode(data)},
          where: 'id=?',
          whereArgs: [turn],
        );
      }
    }

    await _replay(
      db,
      await journal._root,
      changes,
      false,
      journal._now(),
      onReplayed: truncate,
    );
    if (tail.any((row) => row['kind'] == 'user')) {
      // The transaction already succeeded. Cleanup cannot invalidate it.
      await _pruneAttachments(db);
    }
  });
}

Future<void> _replayEdit(Transaction tx, JournalEntry entry, bool redo) async {
  final payload = entry._payload, table = payload['table'] as String;
  final before = payload[redo ? 'before' : 'after'] as ChatData;
  final after = payload[redo ? 'after' : 'before'] as ChatData;
  final rows = await tx.query(table, where: 'id=?', whereArgs: [entry._id]);
  if (rows.length != 1 ||
      before.entries.any((e) => rows.single[e.key] != e.value)) {
    throw _occupied;
  }
  await tx.update(table, after, where: 'id=?', whereArgs: [entry._id]);
  if (payload.containsKey('basis')) {
    await tx.delete(
      'assistant_order_basis',
      where: 'order_id=?',
      whereArgs: [entry._id],
    );
    if (!redo && payload['basis'] != null) {
      await tx.insert('assistant_order_basis', payload['basis'] as ChatData);
    }
  }
}
