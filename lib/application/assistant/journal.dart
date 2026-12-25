import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/datasources/database/assistant_schema.dart';
import '../../data/datasources/database/database_helper.dart';
import '../../data/models/order.dart';
import '../../data/models/invoice.dart';
import '../../data/services/duplicate_detection_service.dart';
import '../../data/services/ledger_coordinator.dart';
import '../../data/services/receipt_media.dart';
import 'assistant_attachment.dart';
import 'intake.dart';
import 'intake_duplicates.dart';
import 'pairing.dart';
import 'pair_review.dart';
import 'learning.dart';

part 'journal_automation.dart';

part 'journal_files.dart';
part 'journal_replay.dart';
part 'chat_history.dart';
part 'chat_query_pages.dart';
part 'chat_file_index.dart';
part 'agent_storage.dart';
part 'agent_episodes.dart';
part 'preferences.dart';

class JournalConflict implements Exception {
  const JournalConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

const _stale = JournalConflict('账本或选择已变化，请重新预览。');
const _occupied = JournalConflict('记录已有后续关联或人工修改，未改变任何数据。请先处理相关操作。');
const _changed = JournalConflict('原件缺失或已变化，已停止本次操作。');
const _duplicates = JournalConflict('发现重复或需要核对的记录，请重新检查后保存。');
const _table = 'assistant_journal';
const _links = 'invoice_order_relations';
const _lifetime = Duration(days: 30);

class JournalEntry {
  JournalEntry._(
    Map<String, Object?> row,
    this.ledger,
    this.root, {
    Map<String, int>? versions,
  }) : seq = row['seq'] as int,
       batch = row['batch'] as String,
       op = row['op'] as String,
       branch = row['branch'] as String,
       turn = row['turn'] as int,
       kind = row['kind'] as String,
       active = row['active'] == 1,
       time = DateTime.fromMillisecondsSinceEpoch(row['at_ms'] as int),
       _payload = jsonDecode(row['payload'] as String) as Map<String, dynamic>,
       _stamp = jsonDecode(row['stamp'] as String) as Map<String, dynamic> {
    manuallyChanged =
        versions != null &&
        _stamp.entries.any((ref) => (versions[ref.key] ?? 0) != ref.value);
  }

  // Preview only. The replay transaction independently validates every version.
  late final bool manuallyChanged;
  Iterable<String> get references => _stamp.keys;
  final int seq, turn;
  final String batch, branch, kind, op, ledger;
  final bool active;
  final DateTime time;
  final Directory root;
  final Map<String, dynamic> _payload, _stamp;
  bool get _link => kind == 'link' || kind == 'unlink';
  bool get _edit => kind == 'edit';
  bool get _invoice => kind == 'invoice';
  int get _id => _payload['id'] as int;
  String? get hash => _payload['hash'] as String?;
  Map<String, dynamic> get _row => _payload['row'] as Map<String, dynamic>;
  String? get path => _link || _edit
      ? null
      : active
      ? _row['image_path'] as String
      : _retained(root, op, _row['image_path'] as String).path;
  List<String> get linkLabels => _link
      ? ['发票 #${_payload["invoice"]}', '关联订单 #${_payload["order"]}']
      : const [];

  String get label {
    if (_link) return linkLabels.join(' ');
    if (_edit) return _payload['label'] as String;
    final name = _row[_invoice ? 'seller_name' : 'shop_name'];
    final amount = _row[_invoice ? 'total_amount' : 'amount'] as num;
    return '${_invoice ? "发票" : "订单"} #$_id · $name ¥${amount.toStringAsFixed(2)}';
  }
}

class LedgerSnapshot {
  const LedgerSnapshot(this.ledger, this.revision);
  final String ledger;
  final int revision;
  static Future<LedgerSnapshot> read(DatabaseExecutor db) async {
    final state = (await db.query('assistant_state')).single;
    return LedgerSnapshot(state['ledger'] as String, state['revision'] as int);
  }

  Future<void> check(DatabaseExecutor db) async {
    final current = await read(db);
    if (ledger != current.ledger || revision != current.revision) throw _stale;
  }
}

/// The UI holds this immutable value between preview and approval. No tool
/// accepts a file path or an approval token from a model.
class JournalPlan {
  JournalPlan({
    required this.snapshot,
    required this.branch,
    required this.turn,
    required List<IntakeDraft> drafts,
    required Map<int, PairChoice> selected,
    this.onlyInvoices = false,
    this.reviewBatch,
    this.reviewed = false,
    Set<int> preselected = const {},
    String? batch,
  }) : preselected = Set.unmodifiable(preselected),
       batch = batch ?? const Uuid().v4(),
       drafts = List.unmodifiable(drafts),
       selected = Map.unmodifiable(selected),
       expires = DateTime.now().add(const Duration(minutes: 15));
  final LedgerSnapshot snapshot;
  final String branch, batch;
  final int turn;
  final List<IntakeDraft> drafts;
  final Map<int, PairChoice> selected;
  final bool onlyInvoices, reviewed;
  final Set<int> preselected;
  final String? reviewBatch;
  final DateTime expires;
  Map<int, IntakeDraft> get accepted => {
    for (final (index, draft) in drafts.indexed)
      if (draft.canSave && (!onlyInvoices || draft.isInvoice))
        -index - 1: draft,
  };
}

class AssistantJournal {
  AssistantJournal({this.database, this.directory, DateTime Function()? clock})
    : _now = clock ?? DateTime.now;
  final Database? database;
  final Directory? directory;
  final DateTime Function() _now;
  Future<Database> get _db async => database ?? await DatabaseHelper().database;
  Future<Directory> get _root async =>
      directory ?? await getApplicationDocumentsDirectory();

  Future<LedgerSnapshot> snapshot() =>
      LedgerCoordinator.run(() async => LedgerSnapshot.read(await _db));
  Future<void> reconcile() => LedgerCoordinator.run(
    () async => _reconcile(await _db, await _root, _now()),
  );
  Future<List<JournalEntry>> history() => LedgerCoordinator.run(() async {
    final db = await _db;
    final root = await _root;
    await _reconcile(db, root, _now());
    final ledger = await AssistantSchema.identity(db);
    final records = await db.query(_table, orderBy: 'seq DESC');
    if (records.isEmpty) return <JournalEntry>[];
    final versions = {
      for (final row in await db.query('assistant_versions'))
        row['ref'] as String: row['manual'] as int,
    };
    return [
      for (final row in records)
        JournalEntry._(row, ledger, root, versions: versions),
    ];
  });

  Future<void> change(List<JournalEntry> entries, {required bool redo}) =>
      LedgerCoordinator.run(
        () async =>
            _replay(await _db, await _root, List.of(entries), redo, _now()),
      );

  Future<List<LinkBatch>> pendingLinks() => LedgerCoordinator.run(
    () async => (await _db).transaction((db) async {
      await _syncOrderReminders(db);
      final ledger = await AssistantSchema.identity(db);
      final groups = <String, List<Invoice>>{};
      final rows = await db.rawQuery('$_pendingBills ORDER BY p.rowid DESC');
      for (final row in rows) {
        (groups[row['batch'] as String] ??= []).add(Invoice.fromJson(row));
      }
      return [
        for (final e in groups.entries) LinkBatch(ledger, e.key, e.value),
      ];
    }),
  );

  Future<List<PairPreview>> savedPreview(LinkBatch batch) =>
      LedgerCoordinator.run(
        () async => (await _db).transaction((tx) async {
          await _checkReminder(tx, batch);
          return PairReview.saved(tx, batch.invoiceIds);
        }),
      );

  Future<void> dismissLinks(LinkBatch batch) => LedgerCoordinator.run(() async {
    await (await _db).transaction((tx) async {
      await _checkReminder(tx, batch);
      for (final id in batch.invoices.keys) {
        final removed = await tx.delete(
          'assistant_pending_links',
          where: 'batch=? AND invoice_id=?',
          whereArgs: [batch.id, id],
        );
        if (removed != 1) throw _stale;
      }
    });
  });

  Future<String> commit(JournalPlan plan, {bool Function()? cancelled}) =>
      _commit(plan, cancelled: cancelled);
  Future<String> _commit(
    JournalPlan plan, {
    _AutoCommit? auto,
    Future<void> Function(Transaction, int)? onInsert,
    bool Function()? cancelled,
  }) => LedgerCoordinator.run(() async {
    final db = await _db, root = await _root;
    final accepted = plan.accepted;
    final saved = plan.reviewBatch != null;
    if ((!saved && accepted.isEmpty) ||
        saved &&
            (plan.selected.isEmpty || plan.drafts.isNotEmpty || auto != null) ||
        plan.branch.isEmpty ||
        plan.onlyInvoices && plan.selected.isNotEmpty) {
      throw _stale;
    }
    if (await AssistantSchema.identity(db) != plan.snapshot.ledger) {
      throw _stale;
    }
    final existing = await db.query(
      _table,
      columns: ['active'],
      where: 'batch=?',
      whereArgs: [plan.batch],
    );
    if (existing.isNotEmpty) {
      if (existing.any((r) => r['active'] != 1)) throw _stale;
      return plan.batch;
    }
    await plan.snapshot.check(db);
    void valid() {
      if (_now().isAfter(plan.expires) || cancelled?.call() == true) {
        throw _stale;
      }
    }

    valid();
    final checked = saved
        ? <IntakeDraft>[]
        : await IntakeDuplicates().check(
            plan.drafts,
            orders: (await db.query('orders')).map(Order.fromJson).toList(),
            invoices: (await db.query(
              'invoices',
            )).map(Invoice.fromJson).toList(),
          );
    for (final key in accepted.keys) {
      if (!checked[-key - 1].canSave) throw _duplicates;
    }
    final paths = <int, File>{};
    final ids = <int, int>{};
    final jobs = <int, String>{};
    try {
      for (final entry in accepted.entries) {
        valid();
        final draft = entry.value;
        final op = jobs[entry.key] = const Uuid().v4();
        final file = _target(root, op, draft.path);
        paths[entry.key] = file;
        await _copyChecked(root, op, File(draft.path), file, draft.hash);
      }
      await db.transaction((tx) async {
        await plan.snapshot.check(tx);
        valid();
        if (auto != null && !await AssistantLearning.canSave(tx)) throw _stale;
        // Compute the prediction before writing any labels or changing availability.
        if (saved || auto != null) await _syncOrderReminders(tx);
        final previews = saved
            ? await _savedReview(tx, plan)
            : (auto != null || plan.reviewed || plan.preselected.isNotEmpty) &&
                  !plan.onlyInvoices
            ? await PairReview.inTransaction(tx, plan.drafts)
            : <PairPreview>[];
        final suggestions =
            (auto != null && accepted.length == plan.drafts.length ||
                plan.preselected.isNotEmpty)
            ? await AssistantLearning.automatic(tx, previews)
            : <int, PairChoice>{};
        for (final key in plan.preselected) {
          if (!_sameGroup(suggestions[key], plan.selected[key])) throw _stale;
        }
        final selected = auto == null ? plan.selected : suggestions;
        await tx.update('assistant_state', {'applying': 1});
        Future<int> record(
          String op,
          String kind,
          Map<String, Object?> payload,
          List<String> refs,
        ) async {
          return tx.insert(_table, {
            'op': op,
            'batch': plan.batch,
            'branch': plan.branch,
            'turn': plan.turn,
            'kind': kind,
            'payload': jsonEncode(payload),
            'stamp': jsonEncode(await _versions(tx, refs)),
            'at_ms': _now().millisecondsSinceEpoch,
          });
        }

        for (final entry in accepted.entries) {
          final d = entry.value;
          final file = paths[entry.key]!;
          final date = DateFormatter.formatStorage(d.date!);
          final row = d.isInvoice
              ? Invoice.create(
                  imagePath: file.path,
                  sellerName: d.name.trim(),
                  invoiceNumber: d.number.trim(),
                  invoiceDate: date,
                  totalAmount: d.amountCents! / 100,
                ).toJson()
              : Order.create(
                  imagePath: file.path,
                  shopName: d.name.trim(),
                  orderNumber: d.number.trim(),
                  orderDate: date,
                  mealTime: d.mealType!.name,
                  amount: d.amountCents! / 100,
                ).toJson();
          final id = ids[entry.key] = await tx.insert(
            d.isInvoice ? 'invoices' : 'orders',
            row,
          );
          if (!d.isInvoice) await _storeBasis(tx, id, d);
          await record(
            jobs[entry.key]!,
            d.isInvoice ? 'invoice' : 'order',
            {
              'id': id,
              'row': {...row, 'id': id},
              'hash': d.hash,
            },
            ['${d.isInvoice ? "i" : "o"}$id'],
          );
        }
        int resolve(int key, bool invoice) {
          if (key > 0) return key;
          if (accepted[key]?.isInvoice != invoice) throw _stale;
          return ids[key]!;
        }

        final used = <int>{};
        for (final link in selected.entries) {
          if (link.value.orders.isEmpty ||
              !saved &&
                  link.key > 0 &&
                  link.value.orders.every((o) => o.key > 0)) {
            throw _stale;
          }
          final invoice = resolve(link.key, true);
          if (link.key > 0 && await _has(tx, 'invoice_id', invoice)) {
            throw _occupied;
          }
          for (final (position, item) in link.value.orders.indexed) {
            final order = resolve(item.key, false);
            if (!used.add(order) || await _has(tx, 'order_id', order)) {
              throw _occupied;
            }
            final op = const Uuid().v4();
            await tx.insert(_links, {
              'invoice_id': invoice,
              'order_id': order,
            }, conflictAlgorithm: ConflictAlgorithm.abort);
            final seq = await record(
              op,
              'link',
              {'invoice': invoice, 'order': order},
              ['i$invoice', 'o$order'],
            );
            if (position == 0) {
              await _holdReminder(tx, seq, invoice);
            }
          }
        }
        final bills = {
          for (final e in accepted.entries)
            if (e.value.isInvoice) e.key: ids[e.key]!,
        };
        final orders = {
          for (final e in accepted.entries)
            if (!e.value.isInvoice) e.key: ids[e.key]!,
        };
        if (auto != null) {
          auto.links = used.length;
          for (final preview in previews) {
            final key = preview.invoice.key;
            if (selected.containsKey(key)) continue;
            final invoice = resolve(key, true);
            // Keep the originating batch of an existing reminder.
            if (await _pendingBatch(tx, invoice) != null) continue;
            // A later intake can supersede a suspended order reminder.
            if (key > 0) {
              await tx.delete(
                'assistant_replay_pending',
                where:
                    "invoice_id=? AND seq IN (SELECT seq FROM assistant_journal WHERE kind='order')",
                whereArgs: [invoice],
              );
            }
            await tx.insert('assistant_pending_links', {
              'batch': plan.batch,
              'invoice_id': invoice,
            });
            auto.review = true;
          }
        } else if (previews.isNotEmpty) {
          await AssistantLearning.observe(
            tx,
            [
              for (final p in previews)
                if (!plan.preselected.contains(p.invoice.key)) p,
            ],
            {
              for (final e in selected.entries)
                if (!plan.preselected.contains(e.key)) e.key: e.value,
            },
            bills,
            orders,
          );
        }
        if (onInsert != null) await onInsert(tx, ids.values.single);
        if (auto != null || plan.preselected.isNotEmpty) {
          await AssistantLearning.watchAutomatic(tx, {
            for (final e in selected.entries)
              if (auto != null || plan.preselected.contains(e.key))
                e.key: e.value,
          }, bills);
        }
        valid();
        await tx.update('assistant_state', {'applying': 0});
      });
    } finally {
      for (final job in jobs.values) {
        await _finishFile(db, root, job);
      }
    }
    LedgerCoordinator.didChange();
    return plan.batch;
  });
}

Future<Map<String, int>> _versions(
  DatabaseExecutor db,
  Iterable<String> refs,
) async {
  final result = <String, int>{};
  for (final key in refs) {
    final rows = await db.query(
      'assistant_versions',
      where: 'ref=?',
      whereArgs: [key],
    );
    result[key] = rows.isEmpty ? 0 : rows.single['manual'] as int;
  }
  return result;
}

Future<bool> _has(DatabaseExecutor db, String column, int id) async =>
    (await db.query(
      _links,
      where: '$column=?',
      whereArgs: [id],
      limit: 1,
    )).isNotEmpty;
