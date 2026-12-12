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
  const LinkBatch(this.ledger, this.id, this.invoiceIds);
  final String ledger, id;
  final Set<int> invoiceIds;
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

  Future<List<LinkBatch>> pendingLinks() => LedgerCoordinator.run(() async {
    final db = await _db;
    final ledger = await AssistantSchema.identity(db);
    final groups = <String, Set<int>>{};
    final rows = await db.rawQuery('''
      SELECT p.batch,p.invoice_id FROM assistant_pending_links p
      JOIN invoices i ON i.id=p.invoice_id
      WHERE NOT EXISTS (SELECT 1 FROM invoice_order_relations r WHERE r.invoice_id=p.invoice_id)
      ORDER BY p.rowid DESC''');
    for (final row in rows) {
      (groups[row['batch'] as String] ??= {}).add(row['invoice_id'] as int);
    }
    return [
      for (final e in groups.entries)
        LinkBatch(ledger, e.key, Set.unmodifiable(e.value)),
    ];
  });

  Future<List<PairPreview>> savedPreview(LinkBatch batch) =>
      LedgerCoordinator.run(
        () async => (await _db).readTransaction((tx) async {
          if (batch.ledger != await AssistantSchema.identity(tx)) throw _stale;
          return PairReview.saved(tx, batch.invoiceIds);
        }),
      );

  Future<void> dismissLinks(LinkBatch batch) => LedgerCoordinator.run(() async {
    final db = await _db;
    if (batch.ledger != await AssistantSchema.identity(db)) throw _stale;
    await db.delete(
      'assistant_pending_links',
      where: 'batch=?',
      whereArgs: [batch.id],
    );
  });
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
