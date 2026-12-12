import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/pair_review.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final date = DateTime(2026, 12, 10);
  final bill = PairItem(-1, '销售方', 5500, date);
  final exact = PairItem(1, '门店', 6000, date, delivery: 500);
  const engine = Pairing();

  test('一张票的上限剪枝、六单限制和预算耗尽都不能被当成唯一答案', () {
    final capped = engine
        .suggest([bill], [exact, PairItem(2, '另一门店', 18000, date)], [])
        .single;
    expect(capped.choices.single.evidence, isTrue);
    expect(capped.complete, isFalse);
    final seven = engine
        .suggest(
          [bill],
          [exact, for (var i = 2; i <= 7; i++) PairItem(i, '门店', 10, date)],
          [],
        )
        .single;
    expect(seven.complete, isFalse);
    expect(seven.choices.every((c) => c.orders.length <= 6), isTrue);

    // Only the second ticket can see the later order. Its truncated search
    // still prevents automation of the first one.
    final later = date.add(const Duration(days: 2));
    final results = const Pairing(budget: 1).suggest(
      [bill, PairItem(-2, '其他销售方', 100, later)],
      [exact, PairItem(2, '新店', 100, later)],
      [],
    );
    expect(results.first.choices.single.evidence, isTrue);
    expect(results.every((p) => !p.complete && p.ambiguous), isTrue);
  });

  test('矛盾或越界的配送费、可开票额不算明确证据', () {
    for (final entry in [
      PairItem(1, '门店', 6000, date, delivery: 0, billable: 5500),
      PairItem(1, '门店', 6000, date, delivery: -1),
      PairItem(1, '门店', 6000, date, delivery: 6000),
      PairItem(1, '门店', 6000, date, billable: 6001),
    ]) {
      expect(entry.basis, isNull);
      expect(
        engine.suggest([bill], [entry], []).single.choices.single.evidence,
        isFalse,
      );
    }
  });

  test('先扣明确费用再搜索，首笔实付已超过常规搜索上界仍能合开', () {
    final result = engine
        .suggest(
          [bill],
          [
            PairItem(1, '门店', 19500, date, delivery: 16500),
            PairItem(2, '门店', 2700, date, billable: 2500),
          ],
          [],
        )
        .single;
    final choice = result.choices.single;
    expect(choice.evidence, isTrue);
    expect(choice.gap, 16700);
    expect(choice.orders.map((o) => o.key), [1, 2]);
  });

  test('先过滤纯旧候选再取展示上限，且保留它们带来的歧义', () {
    final result = engine
        .suggest(
          [PairItem(42, '销售方', 5500, date)],
          [
            for (var id = 1; id <= 9; id++) PairItem(id, '门店$id', 5500, date),
            PairItem(-1, '新门店', 5700, date),
          ],
          [],
          currentBatchOnly: true,
        )
        .single;
    expect(result.choices.single.orders.single.key, -1);
    expect(result.hasHistoricalAlternative, isTrue);
    expect(result.complete, isFalse);
    expect(result.ambiguous, isTrue);
  });

  group('transactional review', () {
    late Database db;
    final invoiceDraft = IntakeDraft(
      path: 'bill.jpg',
      hash: 'b',
      name: '销售方',
      isInvoice: true,
      amountCents: 5500,
      date: date,
      checked: true,
    );
    final orderDraft = IntakeDraft(
      path: 'order.jpg',
      hash: 'a',
      name: '门店',
      isInvoice: false,
      amountCents: 6000,
      deliveryCents: 500,
      date: date,
      mealType: MealTime.lunch,
      checked: true,
    );

    setUp(() async {
      sqfliteFfiInit();
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      addTearDown(db.close);
      await db.execute(
        'CREATE TABLE invoices(id INTEGER PRIMARY KEY, invoice_date TEXT, total_amount REAL, seller_name TEXT, updated_at TEXT)',
      );
      await db.execute(
        'CREATE TABLE orders(id INTEGER PRIMARY KEY, order_date TEXT, amount REAL, shop_name TEXT, updated_at TEXT)',
      );
      await db.execute(
        'CREATE TABLE invoice_order_relations(invoice_id INTEGER, order_id INTEGER)',
      );
      await db.execute(
        "INSERT INTO invoices VALUES(1,'2026-12-10',55,'销售方','b1')",
      );
      await db.execute(
        "INSERT INTO orders VALUES(1,'2026-12-09',60,'门店','o1')",
      );
    });

    test('只上传新票时，已有未占用发票仍会与它竞争已有订单', () async {
      final result = await db.transaction(
        (tx) => PairReview.inTransaction(tx, [invoiceDraft]),
      );
      expect(result.single.invoice.key, -1);
      expect(result.single.choices.single.orders.single.key, 1);
      expect(result.single.overlap, isTrue);
      expect(result.single.ambiguous, isTrue);
    });

    test('旧发票同时匹配新单和纯旧单时，展示新单但不能自动确认', () async {
      final result = (await PairReview(
        database: db,
      ).preview([orderDraft])).single;
      expect(result.invoice.key, 1);
      expect(result.choices.single.orders.single.key, -1);
      expect(result.hasHistoricalAlternative, isTrue);
      expect(result.ambiguous, isTrue);
    });

    test('指定已存发票可选纯旧订单，只有相同人工版本的辅助金额有效', () async {
      await db.execute(
        'CREATE TABLE assistant_order_basis(order_id INTEGER PRIMARY KEY, delivery INTEGER, billable INTEGER, manual INTEGER NOT NULL)',
      );
      await db.execute(
        'CREATE TABLE assistant_versions(ref TEXT PRIMARY KEY, manual INTEGER NOT NULL)',
      );
      await db.execute(
        'INSERT INTO assistant_order_basis VALUES(1,500,5500,0)',
      );
      Future<PairChoice> choice() async =>
          (await PairReview.saved(db, {1})).single.choices.single;
      expect((await choice()).evidence, isTrue);
      await db.execute("INSERT INTO assistant_versions VALUES('o1',1)");
      expect((await choice()).evidence, isFalse);
      await db.execute('UPDATE assistant_order_basis SET manual=1');
      expect((await choice()).evidence, isTrue);
      await db.execute('INSERT INTO invoice_order_relations VALUES(1,1)');
      expect(await PairReview.saved(db, {1}), isEmpty);
    });

    test('待核对旧票早于查询窗口仍可手选，截断和未展示的其他票保留竞争标志', () async {
      final batch = db.batch();
      for (var i = 2; i <= 52; i++) {
        batch.rawInsert(
          "INSERT INTO invoices VALUES(?,'2026-12-11',55,'另一家','x')",
          [i],
        );
      }
      await batch.commit(noResult: true);
      final result = (await PairReview.saved(db, {1})).single;
      expect(result.invoice.key, 1);
      expect(result.choices.single.orders.single.key, 1);
      expect(result.overlap, isTrue);
      expect(result.complete, isFalse);
    });
  });
}
