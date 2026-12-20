import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../data/datasources/database/assistant_schema.dart';
import '../../data/datasources/database/database_helper.dart';
import '../../data/services/ledger_coordinator.dart';
import 'pair_review.dart';
import 'pairing.dart';

const _learning = 'assistant_learning';
const _grants = 'assistant_grants';
const _required = 10;
const _window = 180;

String _digest(Object data) =>
    sha256.convert(utf8.encode(jsonEncode(data))).toString();
DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

class LearningState {
  const LearningState(this.autoSave, this.sellers, {required this.hasLearning});
  final bool hasLearning;
  final bool autoSave;
  final List<SellerLearning> sellers;
}

class SellerLearning {
  SellerLearning._({
    required this.seller,
    required this.shop,
    required this.enabled,
    required this.eligible,
    required this.reason,
    required this.trusted,
    required this.samples,
    required this.correct,
    required this.previews,
    required this.needsReview,
    required List<PairHistory> history,
    required this._categories,
    required this._stamp,
  }) : history = List.unmodifiable(history);

  final String seller, reason;
  final String? shop;
  final bool enabled, eligible;
  final int trusted, samples, correct, previews, needsReview;
  int get reviewed => samples;
  final List<PairHistory> history;
  final Set<String> _categories;
  final String _stamp;
}

/// The UI verifies this exact snapshot. Checking both ledger identity and
/// revision rejects a restore, transfer, or edit followed by a manual revert.
class _Snapshot extends PairHistory {
  _Snapshot(PairHistory item, this.stamp, this.revision, bool trusted)
    : super(item.invoice, List.unmodifiable(item.orders), trusted: trusted);
  final String stamp;
  final int revision;
}

String _stamp(String ledger, PairHistory history) {
  List<Object?> fields(PairItem row) => [
    row.key,
    row.name,
    row.cents,
    row.date.toIso8601String(),
    row.version,
  ];
  final sorted = history.orders.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return _digest([ledger, fields(history.invoice), ...sorted.map(fields)]);
}

enum VerificationIssue {
  missingSeller,
  shop,
  orderAfterInvoice,
  shortfall,
  futureInvoice,
}

VerificationIssue? _issue(PairHistory h) {
  if (h.invoice.normalized.isEmpty) return VerificationIssue.missingSeller;
  if (h.shop == null) return VerificationIssue.shop;
  if (h.orders.any((o) => o.date.isAfter(h.invoice.date))) {
    return VerificationIssue.orderAfterInvoice;
  }
  if (h.orders.fold<int>(0, (n, o) => n + o.cents) < h.invoice.cents) {
    return VerificationIssue.shortfall;
  }
  return null;
}

bool _valid(PairHistory h) => _issue(h) == null;

bool _same(PairItem original, PairItem current) =>
    original.normalized == current.normalized &&
    original.cents == current.cents &&
    _day(original.date) == _day(current.date) &&
    (original.key < 0 || original.version == current.version);

/// Only fully explained totals can become automated. A coincidental amount
/// match, inferred delivery fee or historical pattern is a suggestion only.
String? _category(PairPreview preview) {
  final invoice = preview.invoice;
  if (preview.ambiguous || invoice.cents <= 0 || invoice.normalized.isEmpty) {
    return null;
  }
  final choice = preview.choices.single;
  if (!choice.evidence || choice.orders.isEmpty) return null;
  final keys = <int>{}, shops = <String>{};
  int sum = 0, billable = 0;
  for (final item in choice.orders) {
    final value = item.basis;
    if (value == null ||
        value <= 0 ||
        value > item.cents ||
        item.normalized.isEmpty ||
        !keys.add(item.key) ||
        item.date.isAfter(invoice.date)) {
      return null;
    }
    shops.add(item.normalized);
    billable += value;
    sum += item.cents;
  }
  if (shops.length != 1 ||
      billable != invoice.cents ||
      sum - invoice.cents != choice.gap) {
    return null;
  }
  return '${keys.length == 1 ? 'single' : 'group'}_${choice.gap == 0 ? 'equal' : 'gap'}';
}

class AssistantLearning {
  AssistantLearning({this.database, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final Database? database;
  final DateTime Function() _clock;

  Future<T> _run<T>(Future<T> Function(DatabaseExecutor tx) action) =>
      LedgerCoordinator.run(() async {
        final db = database ?? await DatabaseHelper().database;
        return db.transaction(action);
      }, generation: LedgerCoordinator.generation);

  static Future<bool> canSave(DatabaseExecutor tx) async =>
      (await tx.query('assistant_save', limit: 1)).isNotEmpty;
  static Future<bool> hasEnabled(DatabaseExecutor tx) async =>
      (await tx.query(_grants, limit: 1)).isNotEmpty;

  Future<LearningState> load() =>
      _run((tx) => _state(tx, _clock(), revoke: true));

  Future<void> setAutoSave(bool value) => _run((tx) async {
    if (value) {
      await tx.insert('assistant_save', {
        'id': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await tx.delete('assistant_save');
    }
  });

  Future<void> clear() => _run(AssistantSchema.clearLearning);

  VerificationIssue? verificationIssue(PairHistory history) =>
      _issue(history) ??
      (_day(history.invoice.date).isAfter(_day(_clock()))
          ? VerificationIssue.futureInvoice
          : null);

  bool canVerify(PairHistory history) => verificationIssue(history) == null;

  Future<void> verify(PairHistory history, bool value) => _run((tx) async {
    if (history is! _Snapshot) throw const LedgerChanged();
    final current = (await _state(tx, _clock(), revoke: true)).sellers
        .expand((s) => s.history)
        .whereType<_Snapshot>()
        .where((h) => h.invoice.key == history.invoice.key)
        .firstOrNull;
    if (current == null ||
        current.stamp != history.stamp ||
        current.revision != history.revision ||
        current.trusted != history.trusted) {
      throw const LedgerChanged();
    }
    final key = _digest(current.invoice.normalized);
    final id = current.invoice.key;
    if (!value) {
      await tx.delete(_grants, where: 'seller=?', whereArgs: [key]);
      await tx.delete(_learning, where: 'invoice_id=?', whereArgs: [id]);
    } else if (!current.trusted) {
      if (!canVerify(current)) {
        throw const LedgerChanged();
      }
      // Verifying an existing mapping cannot manufacture a preview label.
      await tx.insert(_learning, {
        'invoice_id': id,
        'seller': key,
        'stamp': current.stamp,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  });

  Future<void> enable(SellerLearning seller, bool value) => _run((tx) async {
    final current = (await _state(
      tx,
      _clock(),
    )).sellers.where((s) => s.seller == seller.seller).firstOrNull;
    if (current == null || current._stamp != seller._stamp) {
      throw const LedgerChanged();
    }
    final key = _digest(current.seller);
    if (!value) {
      await tx.delete(_grants, where: 'seller=?', whereArgs: [key]);
    } else {
      if (!current.eligible || current.shop == null) {
        throw const LedgerChanged();
      }
      await tx.insert(_grants, {
        'seller': key,
        'shop': _digest(current.shop!),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  });

  static Future<LearningState> _state(
    DatabaseExecutor tx,
    DateTime now, {
    bool revoke = false,
    List<PairHistory>? history,
  }) async {
    final state = (await tx.query('assistant_state')).single;
    final ledger = state['ledger'] as String;
    final revision = state['revision'] as int;
    final records = {
      for (final row in await tx.query(_learning)) row['invoice_id']: row,
    };
    final grants = {
      for (final row in await tx.query(_grants)) row['seller']: row['shop'],
    };
    final grouped = <String, List<_Snapshot>>{};
    final known = <int>{};
    for (final h in history ?? await PairReview.history(tx, withBasis: true)) {
      final name = h.invoice.normalized;
      if (name.isEmpty) continue;
      final stamp = _stamp(ledger, h);
      known.add(h.invoice.key);
      (grouped[name] ??= []).add(
        _Snapshot(
          h,
          stamp,
          revision,
          _valid(h) && records[h.invoice.key]?['stamp'] == stamp,
        ),
      );
    }
    // PairReview omits incomplete records. They still prevent automatic use.
    final unresolved = <String>{};
    final unselected = <String, int>{};
    final from = DateTime(now.year, now.month, now.day - _window + 1);
    final today = _day(now);
    bool recent(DateTime date) =>
        !date.isBefore(from) && !_day(date).isAfter(today);
    for (final row in await tx.rawQuery('''
      SELECT i.id,i.seller_name,EXISTS(SELECT 1 FROM invoice_order_relations r
        WHERE r.invoice_id=i.id) AS linked FROM invoices i
    ''')) {
      final name = normalizeParty(row['seller_name']?.toString() ?? '');
      if (name.isEmpty) continue;
      if (row['linked'] == 1 && !known.contains(row['id'])) {
        unresolved.add(name);
        grouped.putIfAbsent(name, () => []);
      }
      final record = records[row['id']];
      if (record?['observed_ms'] case final int ms) {
        if (record?['stamp'] == null &&
            recent(DateTime.fromMillisecondsSinceEpoch(ms))) {
          grouped.putIfAbsent(name, () => []);
          unselected.update(name, (v) => v + 1, ifAbsent: () => 1);
        }
      }
    }

    final sellers = <SellerLearning>[];
    for (final entry in grouped.entries) {
      final seller = entry.key, key = _digest(seller);
      final history = entry.value
        ..sort((a, b) => b.invoice.date.compareTo(a.invoice.date));
      final shops = history.map((h) => h.shop).toSet();
      final shop = shops.length == 1 ? shops.single : null;
      final counts = <String, int>{};
      final days = <DateTime>{};
      var trusted = 0, samples = 0, correct = 0, covered = 0;
      for (final h in history) {
        if (!h.trusted || !recent(h.invoice.date)) continue;
        trusted++;
        days.add(_day(h.invoice.date));
        final row = records[h.invoice.key]!;
        final ms = row['observed_ms'] as int?;
        if (ms == null ||
            !recent(DateTime.fromMillisecondsSinceEpoch(ms)) ||
            row['correct'] == null) {
          continue;
        }
        samples++;
        if (row['correct'] != 1) continue;
        correct++;
        if (row['category'] case final String type) {
          covered++;
          counts.update(type, (v) => v + 1, ifAbsent: () => 1);
        }
      }
      final qualified = {
        for (final e in counts.entries)
          if (e.value >= _required) e.key,
      };
      final reason = switch (true) {
        _ when unresolved.contains(seller) => '部分关联资料不完整，需要核对。',
        _ when shops.contains(null) => '存在跨店合开或店名不明的发票。',
        _ when shops.length > 1 => '销售方对应多家店，请逐张核对。',
        _ when shop == null => '暂无可核实的关联记录。',
        _
            when history.any(
              (h) => !_valid(h) || h.invoice.date.isAfter(today),
            ) =>
          '开票日期或整组实付存在异常，请先核对。',
        _ when correct != samples => '实际选择与首选组合不一致，已暂停自动关联。',
        _ when trusted < 3 || days.length < 2 => '近 180 天需至少 3 张可信发票，跨 2 个开票日。',
        _ when qualified.isEmpty => '同类至少需要 10 张证据完整、整组命中的真实选择。',
        _ => '',
      };
      final eligible = reason.isEmpty;
      final enabled = eligible && grants[key] == _digest(shop!);
      final previews = samples + (unselected[seller] ?? 0);
      sellers.add(
        SellerLearning._(
          seller: seller,
          shop: shop,
          enabled: enabled,
          eligible: eligible,
          reason: eligible
              ? (enabled ? '仅对已验证的同类单据自动关联。' : '已满足条件，可开启自动关联。')
              : reason,
          trusted: trusted,
          samples: samples,
          correct: correct,
          previews: previews,
          needsReview: previews - covered,
          history: history,
          categories: qualified,
          stamp: _digest([
            ledger,
            revision,
            seller,
            enabled,
            for (final h in history) [h.stamp, h.trusted],
          ]),
        ),
      );
    }
    // A read-only preselection filters expired/conflicting grants without
    // writes. At the next settings load or human review retire them for good,
    // before fresh samples could bring the count back above the threshold.
    if (revoke) {
      for (final seller in sellers) {
        if (seller.enabled) grants.remove(_digest(seller.seller));
      }
      for (final seller in grants.keys) {
        await tx.delete(_grants, where: 'seller=?', whereArgs: [seller]);
      }
    }
    sellers.sort((a, b) => a.seller.compareTo(b.seller));
    // Historical links alone are ledger data, not records cleared by this action.
    // An order can have a recorded delivery fee before the first invoice exists.
    final hasLearning =
        records.isNotEmpty ||
        sellers.any((seller) => seller.enabled) ||
        (await tx.rawQuery(
          'SELECT 1 FROM assistant_order_basis UNION ALL SELECT 1 FROM assistant_replay_basis LIMIT 1',
        )).isNotEmpty;
    return LearningState(
      await canSave(tx),
      List.unmodifiable(sellers),
      hasLearning: hasLearning,
    );
  }

  static Future<Map<int, PairChoice>> automatic(
    DatabaseExecutor tx,
    List<PairPreview> previews, {
    DateTime? now,
  }) async {
    if (previews.isEmpty || !await hasEnabled(tx)) return const {};
    final time = now ?? DateTime.now();
    final rules = {
      for (final s in (await _state(tx, time)).sellers)
        if (s.enabled) s.seller: s,
    };
    final uses = <int, int>{};
    final bills = <int, int>{};
    for (final p in previews) {
      bills.update(p.invoice.key, (v) => v + 1, ifAbsent: () => 1);
      for (final c in p.choices) {
        for (final o in c.orders) {
          uses.update(o.key, (v) => v + 1, ifAbsent: () => 1);
        }
      }
    }
    final selected = <int, PairChoice>{};
    for (final p in previews) {
      final rule = rules[p.invoice.normalized];
      if (rule == null ||
          !rule._categories.contains(_category(p)) ||
          bills[p.invoice.key] != 1 ||
          _day(p.invoice.date).isAfter(_day(time))) {
        continue;
      }
      final choice = p.choices.single;
      if (choice.orders.any(
        (o) => uses[o.key] != 1 || o.normalized != rule.shop,
      )) {
        continue;
      }
      if (p.invoice.key > 0 &&
          choice.orders.every((o) => o.key > 0) &&
          (await tx.query(
            'assistant_pending_links',
            where: 'invoice_id=?',
            whereArgs: [p.invoice.key],
            limit: 1,
          )).isEmpty) {
        continue;
      }
      if (!await _free(tx, p.invoice, true)) continue;
      var available = true;
      for (final order in choice.orders) {
        if (!await _free(tx, order, false)) {
          available = false;
          break;
        }
      }
      if (available) selected[p.invoice.key] = choice;
    }
    return selected;
  }

  static Future<bool> _free(
    DatabaseExecutor tx,
    PairItem row,
    bool invoice,
  ) async {
    if (row.key <= 0) return row.key < 0;
    final sql = invoice
        ? '''SELECT i.*,i.id AS invoice_id,i.updated_at AS ticket_version
        FROM invoices i WHERE i.id=? AND NOT EXISTS
        (SELECT 1 FROM invoice_order_relations WHERE invoice_id=i.id)'''
        : '''SELECT o.*,b.delivery AS _delivery,b.billable AS _billable FROM orders o
        LEFT JOIN assistant_versions v ON v.ref='o'||o.id
        LEFT JOIN assistant_order_basis b ON b.order_id=o.id AND b.manual=COALESCE(v.manual,0)
        WHERE o.id=? AND NOT EXISTS
        (SELECT 1 FROM invoice_order_relations WHERE order_id=o.id)''';
    final result = await tx.rawQuery(sql, [row.key]);
    if (result.length != 1) return false;
    final actual = PairReview.item(result.single, invoice);
    return actual != null &&
        _same(row, actual) &&
        (invoice || actual.basis == row.basis);
  }

  // Called only after a human choice has committed its complete set of links
  // in this transaction. Never regenerate predictions from hindsight.
  static Future<void> observe(
    DatabaseExecutor tx,
    List<PairPreview> previews,
    Map<int, PairChoice> selected,
    Map<int, int> invoiceIds,
    Map<int, int> orderIds, {
    DateTime? now,
  }) async {
    if (previews.isEmpty) return;
    final ledger = await AssistantSchema.identity(tx);
    final history = await PairReview.history(tx);
    final timestamp = now ?? DateTime.now();
    if (await hasEnabled(tx)) {
      await _state(tx, timestamp, revoke: true, history: history);
    }
    final actual = {for (final h in history) h.invoice.key: h};
    final labeled = {
      for (final row in await tx.query(
        _learning,
        columns: ['invoice_id'],
        where: 'stamp IS NOT NULL',
      ))
        row['invoice_id'],
    };
    final when = timestamp.millisecondsSinceEpoch;
    int? orderId(PairItem item) => item.key > 0 ? item.key : orderIds[item.key];
    for (final preview in previews) {
      final invoice = preview.invoice, key = invoice.key;
      final id = key > 0 ? key : invoiceIds[key];
      if (id == null || id <= 0 || invoice.normalized.isEmpty) continue;
      final seller = _digest(invoice.normalized);
      final choice = selected[key];
      if (choice == null) {
        if (!actual.containsKey(id)) {
          await tx.insert(_learning, {
            'invoice_id': id,
            'seller': seller,
            'observed_ms': when,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        continue;
      }
      if (!labeled.add(id)) continue;
      final h = actual[id];
      if (h == null ||
          !_valid(h) ||
          !_same(invoice, h.invoice) ||
          choice.orders.length != h.orders.length) {
        continue;
      }
      final accepted = {for (final item in h.orders) item.key: item};
      final chosen = choice.orders.map(orderId).toSet();
      if (chosen.length != accepted.length ||
          !chosen.containsAll(accepted.keys) ||
          choice.orders.any((o) => !_same(o, accepted[orderId(o)]!))) {
        continue;
      }
      final top = preview.choices.firstOrNull;
      if (top == null) continue;
      final predicted = top.orders.map(orderId).toSet();
      final correct =
          predicted.length == chosen.length && predicted.containsAll(chosen);
      await tx.insert(_learning, {
        'invoice_id': id,
        'seller': seller,
        'stamp': _stamp(ledger, h),
        'observed_ms': when,
        'correct': correct ? 1 : 0,
        'category': _category(preview),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (!correct) {
        await tx.delete(_grants, where: 'seller=?', whereArgs: [seller]);
      }
    }
  }

  // Watch for later corrections without making an automatic result a vote.
  static Future<void> watchAutomatic(
    DatabaseExecutor tx,
    Map<int, PairChoice> selected,
    Map<int, int> invoiceIds,
  ) async {
    for (final key in selected.keys) {
      final id = key > 0 ? key : invoiceIds[key];
      if (id == null) continue;
      final rows = await tx.query(
        'invoices',
        columns: ['seller_name'],
        where: 'id=?',
        whereArgs: [id],
      );
      if (rows.isEmpty) continue;
      final name = normalizeParty(
        (rows.single['seller_name'] as String?) ?? '',
      );
      if (name.isEmpty) continue;
      await tx.insert(_learning, {
        'invoice_id': id,
        'seller': _digest(name),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}
