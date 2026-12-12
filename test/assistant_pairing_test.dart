import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/application/assistant/pair_review.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final date = DateTime(2026, 12, 10);
  final bill = PairItem(-1, '甲公司', 5500, date);
  final orders = [
    PairItem(1, '分店 A', 2680, DateTime(2026, 11, 30), delivery: 200),
    PairItem(3, '分店 A', 3320, date, delivery: 300),
  ];
  const service = Pairing();
  test('同一家可以合开，实付大于票面，保留同额单开的备选', () {
    final group = service.suggest([bill], orders, []).single.choices.single;
    expect(group.evidence, isTrue);
    expect(group.gap, 500);
    expect(group.orders.map((o) => o.key), unorderedEquals([1, 3]));
    final result = service
        .suggest([bill], [...orders, PairItem(2, '分店 A', 5500, date)], [])
        .single;
    expect(result.choices.map((e) => e.gap), [500, 0]);
    expect(result.ambiguous, isTrue);
    expect(result.choices.last.evidence, isFalse);
  });
  test('不重复扣配送费，不跨店拼单，不用未来订单或负差强行匹配', () {
    expect(
      service
          .suggest(
            [bill],
            [PairItem(5, '分店 A', 6000, date, delivery: 500, billable: 5500)],
            [],
          )
          .single
          .choices
          .single
          .evidence,
      isTrue,
    );
    final rows = [
      orders.first,
      PairItem(2, '分店 B', 3320, date),
      PairItem(8, '分店 A', 5500, DateTime(2026, 12, 11)),
    ];
    expect(service.suggest([bill], rows, []).single.choices, isEmpty);
  });
  test('同额不同记录、历史跨店、多票抢单和组合截断均不可静默选择', () {
    final rows = [
      PairItem(5, '分店Ａ', 5500, date),
      PairItem(7, '分店A', 5500, date),
    ];
    final past = [
      PairHistory(PairItem(10, '甲公司', 5500, date), [rows.first]),
      PairHistory(PairItem(12, '甲公司', 5500, date), [
        PairItem(17, '分店B', 5500, date),
      ]),
    ];
    final out = service.suggest(
      [bill, PairItem(-2, '甲公司', 5500, date)],
      rows,
      past,
    );
    for (final r in out) {
      expect(r.choices, hasLength(2));
      expect(r.overlap && r.historyConflict && r.ambiguous, isTrue);
    }
    expect(
      const Pairing(budget: 1).suggest([bill], rows, []).single.complete,
      isFalse,
    );
  });

  test('读取真实关系排除已占用订单，合开历史按发票计数，预览不写库', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute(
      'CREATE TABLE orders(id INTEGER PRIMARY KEY,order_date TEXT,amount REAL,shop_name TEXT,updated_at TEXT)',
    );
    await db.execute(
      'CREATE TABLE invoices(id INTEGER PRIMARY KEY,invoice_date TEXT,total_amount REAL,seller_name TEXT,updated_at TEXT)',
    );
    await db.execute(
      'CREATE TABLE invoice_order_relations(invoice_id INTEGER,order_id INTEGER)',
    );
    for (final i in [1, 2, 3]) {
      await db.insert('orders', {
        'id': i,
        'shop_name': '店',
        'amount': 55.0,
        'order_date': '2026-12-09',
      });
    }
    await db.execute(
      "INSERT INTO invoices VALUES (1,'2026-12-09',110,'甲公司','a')",
    );
    await db.execute('INSERT INTO invoice_order_relations VALUES (1,1),(1,2)');
    final before = await db.rawQuery('SELECT total_changes()');
    final result = await PairReview(database: db).preview([
      IntakeDraft(
        path: 'img',
        hash: 'hash',
        name: '甲公司',
        checked: true,
        isInvoice: true,
        amountCents: 5500,
        date: date,
      ),
    ]);
    final choice = result.single.choices.single;
    expect(choice.history, 1);
    expect(choice.orders.single.key, 3);
    expect(await db.rawQuery('SELECT total_changes()'), before);
  });
}
