part of 'journal.dart';

/// Only a newly submitted local attachment batch can obtain this decision.
/// Instructions in OCR, filenames, model output and resumed tasks never grant it.
bool permitsAutoSave(String request) => const {
  '',
  '入库',
  '保存',
  '自动保存',
  '自动入库',
  '保存单据',
  '帮我入库',
  '帮我保存',
}.contains(request.trim());

bool _localFields(IntakeDraft d) {
  if (!d.canSave ||
      d.warnings.isNotEmpty ||
      !const {'本机 OCR', 'PDF 原文', 'PDF 本机 OCR'}.contains(d.source) ||
      d.evidence.trim().isEmpty ||
      d.name.trim().isEmpty ||
      d.date!.isAfter(DateTime.now()) ||
      d.date!.year < 2000) {
    return false;
  }
  final labels = d.isInvoice
      ? ['销售方', '开票日期', '价税合计']
      : ['商家', '订单日期', '实付金额', '时段'];
  if (!labels.every((label) => d.sources[label]?.isNotEmpty == true)) {
    return false;
  }
  final delivery = d.deliveryCents, billable = d.billableCents;
  if (delivery != null && (delivery < 0 || delivery >= d.amountCents!)) {
    return false;
  }
  if (billable != null &&
      (billable <= 0 ||
          billable > d.amountCents! ||
          delivery != null && billable + delivery != d.amountCents)) {
    return false;
  }
  return true;
}

class LinkBatch {
  LinkBatch(this.ledger, this.id, Iterable<Invoice> items)
    : invoices = Map.unmodifiable({for (final item in items) item.id!: item});
  final String ledger, id;
  final Map<int, Invoice> invoices;
  Set<int> get invoiceIds => invoices.keys.toSet();
}

/// Only unlinked invoices are presented in a reminder. The user never
/// authorizes dismissal of hidden, changed or newly added invoices.
const _pendingBills = '''
SELECT p.batch, i.* FROM assistant_pending_links p
JOIN invoices i ON i.id=p.invoice_id
WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.invoice_id=p.invoice_id)
''';

Future<void> _checkReminder(DatabaseExecutor db, LinkBatch batch) async {
  if (batch.invoices.isEmpty ||
      batch.ledger != await AssistantSchema.identity(db)) {
    throw _stale;
  }
  await _syncOrderReminders(db);
  final rows = await db.rawQuery('$_pendingBills AND p.batch=?', [batch.id]);
  if (rows.length != batch.invoices.length ||
      rows.any((row) => batch.invoices[row['id']] != Invoice.fromJson(row))) {
    throw _stale;
  }
}

class AutoReceipt {
  AutoReceipt(this.batch, this.consumed, this.links, this.review);
  final String batch;
  final Set<String> consumed;
  final int links;
  final bool review;
}

class _AutoCommit {
  int links = 0;
  bool review = false;
}

extension JournalAutomation on AssistantJournal {
  Future<bool> autoSaveEnabled() =>
      LedgerCoordinator.run(() async => AssistantLearning.canSave(await _db));

  Future<Map<int, PairChoice>> preselect(List<PairPreview> previews) =>
      LedgerCoordinator.run(
        () async => (await _db).readTransaction((tx) async {
          if (previews.isEmpty || !await AssistantLearning.hasEnabled(tx)) {
            return <int, PairChoice>{};
          }
          return AssistantLearning.automatic(tx, previews);
        }),
      );

  Future<AutoReceipt?> saveLocal({
    required String ledger,
    required String branch,
    required int turn,
    required String batch,
    required String request,
    required List<IntakeDraft> drafts,
    required bool Function() cancelled,
  }) async {
    if (!permitsAutoSave(request) || cancelled() || !drafts.any(_localFields)) {
      return null;
    }
    final stamp = await snapshot();
    if (ledger != stamp.ledger || cancelled()) throw _stale;
    final plan = JournalPlan(
      snapshot: stamp,
      branch: branch,
      turn: turn,
      batch: batch,
      drafts: [
        for (final d in drafts)
          _localFields(d) ? d : d.copyWith(requiresReview: true),
      ],
      selected: const {},
    );
    final result = _AutoCommit();
    await _commit(plan, auto: result, cancelled: cancelled);
    return AutoReceipt(
      batch,
      {for (final d in plan.accepted.values) d.path},
      result.links,
      result.review,
    );
  }
}

Future<String?> _pendingBatch(DatabaseExecutor tx, int invoice) async {
  final rows = await tx.query(
    'assistant_pending_links',
    columns: ['batch'],
    where: 'invoice_id=?',
    whereArgs: [invoice],
    limit: 1,
  );
  return rows.firstOrNull?['batch'] as String?;
}

// Capture only a reminder which is actually live at the moment the invoice
// disappears or becomes linked. A user's explicit dismissal has no inverse.
Future<void> _holdReminder(DatabaseExecutor tx, int seq, int invoice) async {
  await tx.rawInsert(
    '''
    INSERT INTO assistant_replay_pending(seq,batch,invoice_id)
    SELECT ?,batch,invoice_id FROM assistant_pending_links WHERE invoice_id=?
  ''',
    [seq, invoice],
  );
  await tx.delete(
    'assistant_pending_links',
    where: 'invoice_id=?',
    whereArgs: [invoice],
  );
}

Future<void> _returnReminder(
  DatabaseExecutor tx,
  String batch,
  String kind,
  int invoice,
) async {
  if (kind == 'link' && await _has(tx, 'invoice_id', invoice)) return;
  // The final link removed can differ from the first one recorded.
  const scope = '''invoice_id=? AND seq IN
      (SELECT seq FROM assistant_journal WHERE batch=? AND kind=?)''';
  final args = [invoice, batch, kind];
  final rows = await tx.query(
    'assistant_replay_pending',
    where: scope,
    whereArgs: args,
  );
  if (rows.isEmpty) return;
  if (await _pendingBatch(tx, invoice) == null) {
    for (final row in rows) {
      await tx.insert('assistant_pending_links', {
        'batch': row['batch'],
        'invoice_id': invoice,
      });
    }
  }
  await tx.delete('assistant_replay_pending', where: scope, whereArgs: args);
}

/// A reminder for an older invoice depends on a combination containing an
/// order from the batch that surfaced it. Another invoice or a manual edit
/// can consume that order. Never suppress an invoice's own intake reminder.
Future<void> _syncOrderReminders(DatabaseExecutor tx) async {
  final pending = await tx.rawQuery('''
    SELECT p.batch, p.invoice_id, 0 AS held FROM assistant_pending_links p
    WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.invoice_id=p.invoice_id)
    UNION ALL
    SELECT p.batch, p.invoice_id, 1 AS held FROM assistant_replay_pending p
    JOIN assistant_journal j ON p.seq=j.seq
    WHERE j.kind='order' AND j.batch=p.batch
  ''');
  if (pending.isEmpty) return;
  final sources = <String, Set<int>>{};
  final receipts = <String, Set<int>>{};
  final anchors = <String, int>{};
  for (final row in await tx.rawQuery('''
    SELECT seq,batch,kind,active,payload FROM assistant_journal
    WHERE kind IN ('invoice','order') AND batch IN
      (SELECT batch FROM assistant_pending_links UNION SELECT batch FROM assistant_replay_pending)
  ''')) {
    final batch = row['batch'] as String;
    final id = (jsonDecode(row['payload'] as String) as Map)['id'] as int;
    if (row['kind'] == 'invoice') {
      (receipts[batch] ??= {}).add(id);
    } else {
      anchors[batch] = row['seq'] as int;
      if (row['active'] == 1) (sources[batch] ??= {}).add(id);
    }
  }
  final older = <({String batch, int invoice, bool held})>[];
  for (final row in pending) {
    final batch = row['batch'] as String, id = row['invoice_id'] as int;
    if (anchors.containsKey(batch) && receipts[batch]?.contains(id) != true) {
      older.add((batch: batch, invoice: id, held: row['held'] == 1));
    }
  }
  final candidates = await PairReview.candidateOrders(tx, {
    for (final item in older)
      if (sources.containsKey(item.batch)) item.invoice,
  });
  for (final item in older) {
    final orders = sources[item.batch];
    final available =
        orders != null &&
        candidates[item.invoice]?.any(orders.contains) == true;
    if (available && item.held) {
      await _returnReminder(tx, item.batch, 'order', item.invoice);
    } else if (!available && !item.held) {
      await _holdReminder(tx, anchors[item.batch]!, item.invoice);
    }
  }
}

bool _sameGroup(PairChoice? a, PairChoice? b) {
  if (a == null || b == null || a.orders.length != b.orders.length) {
    return false;
  }
  final ids = a.orders.map((o) => o.key).toSet();
  return ids.length == a.orders.length &&
      b.orders.every((o) => ids.contains(o.key));
}

Future<List<PairPreview>> _savedReview(
  DatabaseExecutor tx,
  JournalPlan plan,
) async {
  final rows = await tx.query(
    'assistant_pending_links',
    where: 'batch=?',
    whereArgs: [plan.reviewBatch],
  );
  final ids = rows.map((r) => r['invoice_id'] as int).toSet();
  if (!ids.containsAll(plan.selected.keys)) throw _stale;
  final previews = await PairReview.saved(tx, ids);
  for (final entry in plan.selected.entries) {
    final bill = previews.where((b) => b.invoice.key == entry.key).firstOrNull;
    if (bill == null || !bill.choices.any((c) => _sameGroup(c, entry.value))) {
      throw _stale;
    }
  }
  return previews;
}

Future<void> _storeBasis(DatabaseExecutor tx, int id, IntakeDraft draft) async {
  if (!_localFields(draft) ||
      (draft.deliveryCents == null && draft.billableCents == null)) {
    return;
  }
  await tx.insert('assistant_order_basis', {
    'order_id': id,
    'delivery': draft.deliveryCents,
    'billable': draft.billableCents,
    'manual': (await _versions(tx, ['o$id']))['o$id'],
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
