part of 'journal.dart';

const _timeline = 'assistant_timeline';
typedef ChatData = Map<String, dynamic>;

class ChatEntry {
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
  bool get isTool => kind == 'tool';
  // Only the transaction that commits a ledger change can attach a batch.
  bool get hasLedgerChange => isTool && batch?.isNotEmpty == true;
  bool get boundary => kind == 'clear' || kind == 'summary';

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
  ChatHistory(this.journal) : generation = LedgerCoordinator.generation;
  final AssistantJournal journal;
  final int generation;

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

  Future<List<ChatEntry>> load() => run((db) async {
    final rows = await db.query(_timeline, orderBy: 'id');
    final messages = rows.map(ChatEntry.fromRow).toList();
    await _pruneAttachments(db, messages);
    return messages;
  });

  // Only generated copies live here. Ledger originals have their own lifecycle.
  // A crash between preparing a file and committing a message can leave a copy.
  Future<void> _pruneAttachments(
    Database db,
    Iterable<ChatEntry> messages,
  ) async {
    try {
      final root = Directory(
        p.join(_archive(await journal._root).path, 'chat'),
      );
      if (!await root.exists()) return;
      final ledger = await AssistantSchema.identity(db);
      final keep = {
        for (final message in messages.where((e) => e.kind == 'user'))
          for (final f in message.data['files'] as List? ?? const [])
            '${f['file_id']}${f['ext']}',
      };
      final generated = RegExp(r'^[a-f0-9-]{36}\.(png|jpg|jpeg|webp|pdf)$');
      await for (final dir in root.list(followLinks: false)) {
        if (dir is! Directory ||
            !Uuid.isValidUUID(fromString: p.basename(dir.path))) {
          continue;
        }
        final active = p.basename(dir.path) == ledger;
        await for (final file in dir.list(followLinks: false)) {
          final name = p.basename(file.path);
          if (file is File &&
              generated.hasMatch(name) &&
              !(active && keep.contains(name))) {
            await file.delete();
          }
        }
        if (!active && await dir.list().isEmpty) await dir.delete();
      }
    } catch (_) {
      // Best effort after commit. A later load retries interrupted cleanup.
    }
  }

  Future<ChatEntry> _insert(
    DatabaseExecutor tx,
    String kind,
    String body,
    ChatData data, {
    String? batch,
  }) async {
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
  ]) => run((db) => _insert(db, kind, body, data));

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
    apply,
  ) => run((db) async {
    final batch = const Uuid().v4();
    final receipt = await db.transaction((tx) async {
      if (cancelled()) throw _stale;
      await tx.update('assistant_state', {'applying': 1});
      Future<void> record(
        String kind,
        ChatData payload,
        List<String> refs,
      ) async {
        await tx.insert(_table, {
          'op': const Uuid().v4(),
          'batch': batch,
          'branch': 'harness',
          'turn': turn,
          'kind': kind,
          'payload': jsonEncode(payload),
          'stamp': jsonEncode(await _versions(tx, refs)),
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
        final names = <String>[];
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
          cents += (order.amount * 100).round();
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
          'paid_cents': cents,
          'invoice_cents': (Invoice.fromJson(bills.single).totalAmount * 100)
              .round(),
        };
        return (
          '发票 #$invoice 已${unlink ? '解除关联' : '关联'} ${orders.length} 笔订单',
          result,
        );
      },
    );
  }

  Future<ChatEntry> edit(
    ChatData args,
    ChatData fields,
    int turn,
    bool Function() cancelled,
  ) {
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
      final number = after[bill ? 'invoice_number' : 'order_number'];
      if (number is String &&
          number.isNotEmpty &&
          (await tx.query(
            table,
            where: 'id<>? AND ${bill ? 'invoice_number' : 'order_number'}=?',
            whereArgs: [id, number],
          )).isNotEmpty) {
        throw const JournalConflict('单号重复');
      }
      await tx.update(table, after, where: 'id=?', whereArgs: [id]);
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
    });
  }

  /// Roll back *including* the selected call. Check the exact visible suffix,
  /// so a concurrent reply or an expired receipt can never be silently lost.
  Future<void> rewind(ChatEntry point, int lastId) => run((db) async {
    if (!point.hasLedgerChange) throw const JournalConflict('只有已写入账本的操作可以回滚');
    final tail = await db.query(
      _timeline,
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
    Future<void> truncate(Transaction tx) async {
      if (await tx.delete(_timeline, where: 'id>=?', whereArgs: [point.id]) !=
          tail.length) {
        throw _stale;
      }
    }

    final changes = (await journal.history())
        .where((e) => batches.contains(e.batch) && e.active)
        .toList();
    if (changes.map((e) => e.batch).toSet().length != batches.length) {
      throw const JournalConflict('部分操作已超过 30 天或不可用，未回滚');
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
      try {
        final kept = await db.query(_timeline, where: "kind='user'");
        await _pruneAttachments(db, kept.map(ChatEntry.fromRow));
      } catch (_) {
        // Retry on next load.
      }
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
