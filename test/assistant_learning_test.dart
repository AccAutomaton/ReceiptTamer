import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/learning.dart';
import 'package:receipt_tamer/application/assistant/pair_review.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late AssistantLearning learning;
  late DateTime now;
  const seller = 'Ａ餐饮公司', shop = '小馆一店';
  final stale = throwsA(isA<LedgerChanged>());

  setUp(() async {
    sqfliteFfiInit();
    now = DateTime(2026, 12, 12);
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute('PRAGMA foreign_keys=ON');
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    learning = AssistantLearning(database: db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<SellerLearning> state() async =>
      (await learning.load()).sellers.single;
  Future<int> insert(PairItem item, {bool invoice = false}) =>
      db.insert(invoice ? 'invoices' : 'orders', {
        'image_path': '',
        'created_at': 'v',
        'updated_at': 'v',
        if (invoice) ...{
          'seller_name': item.name,
          'total_amount': item.cents / 100,
          'invoice_date': item.date.toIso8601String(),
        } else ...{
          'shop_name': item.name,
          'amount': item.cents / 100,
          'order_date': item.date.toIso8601String(),
        },
      });
  Future<void> link(int ticket, int order) async {
    await db.insert('invoice_order_relations', {
      'invoice_id': ticket,
      'order_id': order,
    });
  }

  PairPreview proposal({
    int count = 1,
    int? delivery = 200,
    DateTime? date,
    String merchant = shop,
    bool complete = true,
  }) {
    final day = date ?? now;
    final ticket = PairItem(-1, seller, 1000 * count, day);
    final orders = [
      for (var i = 0; i < count; i++)
        PairItem(
          -2 - i,
          merchant,
          1000 + (delivery ?? 200),
          day,
          delivery: delivery,
        ),
    ];
    return const Pairing()
        .suggest([ticket], orders, [], complete: complete)
        .single;
  }

  Future<int> record(
    PairPreview preview, {
    bool legacy = false,
    bool automatic = false,
    bool mismatch = false,
  }) async {
    final bill = await insert(preview.invoice, invoice: true);
    final choice = preview.choices.single;
    final orders = <int, int>{};
    for (final item in choice.orders) {
      final id = await insert(item);
      orders[item.key] = id;
      await link(bill, id);
    }
    if (legacy) return bill;
    if (mismatch) {
      // Same amount, shop and date. A different order id is still a miss.
      final row = choice.orders.first;
      final other = PairItem(
        -99,
        row.name,
        row.cents,
        row.date,
        delivery: row.delivery,
      );
      orders[other.key] = await insert(other);
      preview.choices.insert(
        0,
        PairChoice(
          [other, ...choice.orders.skip(1)],
          choice.gap,
          true,
          1,
          false,
          0,
        ),
      );
    }
    if (automatic) {
      await AssistantLearning.watchAutomatic(db, {-1: choice}, {-1: bill});
    } else {
      await AssistantLearning.observe(
        db,
        [preview],
        {-1: choice},
        {-1: bill},
        orders,
        now: now,
      );
    }
    return bill;
  }

  Future<void> collect(int n, {int count = 1, bool legacy = false}) async {
    for (var i = 0; i < n; i++) {
      await record(
        proposal(
          count: count,
          date: now.subtract(Duration(days: i)),
        ),
        legacy: legacy,
      );
    }
  }

  Future<Map<int, PairChoice>> auto(PairPreview preview) =>
      AssistantLearning.automatic(db, [preview], now: now);

  test('核实旧票可以确认映射，但不能生成历史命中率或自动授权', () async {
    await collect(10, legacy: true);
    final old = await state();
    expect(old.seller, 'A餐饮公司');
    expect(old.trusted, 0);
    for (final item in old.history) {
      await learning.verify(item, true);
    }
    final verified = await state();
    expect(verified.trusted, 10);
    expect(verified.samples, 0);
    expect(verified.eligible, isFalse);
    await expectLater(learning.enable(verified, true), stale);
    expect(await auto(proposal()), isEmpty);
    await learning.verify(verified.history.first, false);
    expect((await state()).trusted, 9);
  });

  test('同类需要真实选择、逐单证据和单独授权，历史单开不能放行合开及零差', () async {
    await collect(9);
    expect((await state()).eligible, isFalse);
    await record(proposal());
    final enough = await state();
    expect(enough.samples, 10);
    expect(enough.eligible, isTrue);
    expect(enough.enabled, isFalse);
    expect(await auto(proposal()), isEmpty);
    await learning.enable(enough, true);
    expect((await auto(proposal())).keys, [-1]);
    expect(await auto(proposal(count: 2)), isEmpty);
    expect(await auto(proposal(delivery: 0)), isEmpty);
    expect(await auto(proposal(delivery: null)), isEmpty);
    expect(await auto(proposal(merchant: '小馆二店')), isEmpty);
    expect(await auto(proposal(complete: false)), isEmpty);
    expect(await auto(proposal()..overlap = true), isEmpty);
    expect(
      await auto(proposal(date: now.add(const Duration(days: 1)))),
      isEmpty,
    );
    now = now.add(const Duration(days: 181));
    expect(
      await db.readTransaction(
        (tx) => AssistantLearning.automatic(tx, [proposal()], now: now),
      ),
      isEmpty,
    );
    expect(await AssistantLearning.hasEnabled(db), isTrue);
    expect((await state()).eligible, isFalse);
    expect(await AssistantLearning.hasEnabled(db), isFalse);
    expect(await auto(proposal()), isEmpty);
  });

  test('合开按整组订单 ID 核对，同额替换一单立即降级', () async {
    await collect(10, count: 2);
    final enough = await state();
    expect(enough.trusted, 10);
    expect(enough.correct, 10);
    await learning.enable(enough, true);
    expect((await auto(proposal(count: 2)))[-1]!.orders, hasLength(2));
    final wrong = await record(proposal(count: 2), mismatch: true);
    final stopped = await state();
    expect(stopped.samples, 11);
    expect(stopped.correct, 10);
    expect(stopped.enabled, isFalse);
    expect(stopped.eligible, isFalse);
    expect(await AssistantLearning.hasEnabled(db), isFalse);
    expect(await auto(proposal(count: 2)), isEmpty);
    await db.delete('invoices', where: 'id=?', whereArgs: [wrong]);
    expect((await state()).eligible, isTrue);
    expect((await state()).enabled, isFalse);
  });

  test('自动结果不能自增可信样本，回退、重做和再次修改令授权失效', () async {
    await collect(10);
    await learning.enable(await state(), true);
    final id = await record(proposal(), automatic: true);
    final result = await state();
    expect(result.trusted, 10);
    expect(result.samples, 10);
    expect(result.history, hasLength(11));
    final order = result.history
        .singleWhere((h) => h.invoice.key == id)
        .orders
        .single
        .key;
    await db.update('assistant_state', {'applying': 1});
    await db.delete(
      'invoice_order_relations',
      where: 'invoice_id=?',
      whereArgs: [id],
    );
    expect(await AssistantLearning.hasEnabled(db), isFalse);
    await link(id, order);
    await db.update('assistant_state', {'applying': 0});
    await learning.enable(await state(), true);
    await db.update(
      'orders',
      {'amount': 20.0},
      where: 'id=?',
      whereArgs: [order],
    );
    expect((await state()).enabled, isFalse);
    expect((await state()).samples, 10);
  });

  test('未选只进入覆盖率，已保存待核对票在真人选定后仅计一次', () async {
    final bill = await insert(proposal().invoice, invoice: true);
    final order = await insert(proposal().choices.single.orders.single);
    await db.rawInsert(
      '''INSERT INTO assistant_order_basis(order_id,delivery,manual)
       VALUES(?,200,(SELECT manual FROM assistant_versions WHERE ref=?))''',
      [order, 'o$order'],
    );
    final preview = (await PairReview.saved(db, {bill})).single;
    await AssistantLearning.observe(db, [preview], {}, {}, {}, now: now);
    expect((await state()).previews, 1);
    expect((await state()).needsReview, 1);
    expect((await state()).trusted, 0);
    await db.update('assistant_state', {'applying': 1});
    await link(bill, order);
    for (var pass = 0; pass < 2; pass++) {
      await AssistantLearning.observe(
        db,
        [preview],
        {bill: preview.choices.single},
        {},
        {},
        now: now,
      );
    }
    await db.update('assistant_state', {'applying': 0});
    final selected = await state();
    expect(selected.samples, 1);
    expect(selected.correct, 1);
    expect(selected.previews, 1);
  });

  test('手工改回原值、跨店合开不能继承原有证据或旧确认', () async {
    final id = await record(proposal());
    final original = (await state()).history.single;
    final order = original.orders.single.key;
    await db.update(
      'orders',
      {'amount': 14.0},
      where: 'id=?',
      whereArgs: [order],
    );
    await db.update(
      'orders',
      {'amount': 12.0},
      where: 'id=?',
      whereArgs: [order],
    );
    expect((await state()).trusted, 0);
    await expectLater(learning.verify(original, true), stale);
    await link(id, await insert(PairItem(-3, '另一家', 500, now)));
    final mixed = await state();
    expect(mixed.shop, isNull);
    expect(learning.canVerify(mixed.history.single), isFalse);
    await expectLater(learning.verify(mixed.history.single, true), stale);
  });

  test('重复安装、清空学习和还原对权限及辅助记录的范围相互独立', () async {
    await collect(10);
    await learning.setAutoSave(true);
    await learning.enable(await state(), true);
    await AssistantSchema.install(db);
    expect((await state()).enabled, isTrue);
    await db.insert('assistant_order_basis', {
      'order_id': 1,
      'delivery': 200,
      'manual': 0,
    });
    await db.insert('assistant_pending_links', {
      'batch': 'abc',
      'invoice_id': 1,
    });
    await learning.clear();
    expect((await state()).trusted, 0);
    expect(await AssistantLearning.canSave(db), isTrue);
    expect(await AssistantLearning.hasEnabled(db), isFalse);
    expect(await db.query('assistant_order_basis'), isEmpty);
    expect(await db.query('assistant_pending_links'), hasLength(1));
    final old = (await state()).history.first;
    await AssistantSchema.reset(db);
    await expectLater(learning.verify(old, true), stale);
    expect(await AssistantLearning.canSave(db), isFalse);
    expect(await db.query('assistant_pending_links'), isEmpty);
    expect((await state()).history, hasLength(10));
  });

  test('清空入口取决于可清理的学习数据，支持尚未开票的实付依据', () async {
    expect((await learning.load()).hasLearning, isFalse);
    final id = await insert(PairItem(-3, shop, 500, now));
    await db.insert('assistant_order_basis', {
      'order_id': id,
      'delivery': 100,
      'manual': 0,
    });
    final pending = await learning.load();
    expect(pending.sellers, isEmpty);
    expect(pending.hasLearning, isTrue);
    await learning.clear();
    final ticket = await insert(PairItem(-5, seller, 400, now), invoice: true);
    await link(ticket, id);
    final associated = await learning.load();
    expect(associated.hasLearning, isFalse);
    await learning.verify(associated.sellers.single.history.single, true);
    expect((await learning.load()).hasLearning, isTrue);
    await learning.clear();
    expect((await learning.load()).hasLearning, isFalse);
    expect((await state()).history, hasLength(1));
  });

  test('历史核实时读取当前订单的配送费和开票依据，手动修改后不沿用', () async {
    final bill = await insert(PairItem(-1, seller, 1600, now), invoice: true);
    final first = await insert(PairItem(-2, shop, 900, now));
    final second = await insert(PairItem(-3, shop, 1000, now));
    await link(bill, first);
    await link(bill, second);
    await db.rawInsert(
      '''
      INSERT INTO assistant_order_basis(order_id,delivery,billable,manual)
      SELECT id, CASE WHEN id=? THEN 100 END, CASE WHEN id=? THEN 800 END, manual
        FROM orders JOIN assistant_versions v ON v.ref='o'||id''',
      [first, second],
    );
    Future<Map<int, PairItem>> current() async => {
      for (final o in (await state()).history.single.orders) o.key: o,
    };
    final before = await current();
    expect(before[first]!.delivery, 100);
    expect(before[second]!.billable, 800);
    await db.update(
      'orders',
      {'amount': 10.0},
      where: 'id=?',
      whereArgs: [first],
    );
    final after = await current();
    expect(after[first]!.delivery, isNull);
    expect(after[second]!.billable, 800);
  });
}
