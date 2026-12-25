import 'dart:convert';
import 'dart:io';
import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/application/assistant/request_images.dart';
import 'package:receipt_tamer/application/assistant/rewind.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';

void main() {
  late Directory root;
  late Database db;
  late AssistantJournal journal;
  late List<IntakeDraft> drafts;
  late JournalPlan plan;
  final date = DateTime(2026, 12, 11);
  Future<IntakeDraft> file(int index, int cents, {bool bill = false}) async {
    final f = File(p.join(root.path, 'job_$index.png'));
    await f.writeAsString('fixture-$index');
    return IntakeDraft(
      path: f.path,
      hash: await intakeDigest(f.path),
      name: bill ? '开票公司' : '门店',
      number: '000$index',
      amountCents: cents,
      isInvoice: bill,
      date: date,
      mealType: bill ? null : MealTime.lunch,
      checked: true,
    );
  }

  Future<JournalPlan> prepare(
    List<IntakeDraft> items, {
    int turn = 1,
    bool withLinks = true,
  }) async => JournalPlan(
    snapshot: await journal.snapshot(),
    branch: 'branch',
    turn: turn,
    drafts: items,
    selected: withLinks
        ? {
            -items.length: PairChoice(
              [
                PairItem(items.length == 1 ? 1 : -1, '门店', 2680, date),
                PairItem(items.length == 1 ? 2 : -2, '门店', 3320, date),
              ],
              500,
              true,
              3,
              true,
              0,
            ),
          }
        : {},
  );
  Future<int> count(String table) async => (await db.query(table)).length;
  final conflict = throwsA(isA<JournalConflict>());
  setUp(() async {
    sqfliteFfiInit();
    root = await Directory.systemTemp.createTemp('rt_ledger_');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys=ON');
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    journal = AssistantJournal(database: db, directory: root);
    drafts = [
      await file(1, 2680),
      await file(2, 3320),
      await file(3, 5500, bill: true),
    ];
    plan = await prepare(drafts);
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  for (final bill in [false, true]) {
    test('${bill ? '发票' : '订单'}回滚不能与手动新增的同号记录冲突，失败保留原回执', () async {
      final table = bill ? 'invoices' : 'orders';
      final number = bill ? 'invoice_number' : 'order_number';
      Future<int> manual(String value) => db.insert(table, {
        number: value,
        'image_path': 'original.png',
        'created_at': '2026-12-11',
        'updated_at': '2026-12-11',
        bill ? 'total_amount' : 'amount': 23.0,
      });
      final history = ChatHistory(journal);
      final turn = await history.append('user', '修改单号');
      final id = await manual('Old123');
      Future<ChatEntry> edit(String value) => history.edit(
        {'kind': bill ? 'invoice' : 'order', 'id': id, 'number': value},
        {number: value},
        turn.id,
        () => false,
      );
      final first = await edit('intermediate');
      final second = await edit('new');
      final conflictId = await manual(' old 123 ');
      await expectLater(edit('OLD123'), conflict);
      await expectLater(history.rewind(first, second.id), conflict);
      expect(
        (await db.query(table, where: 'id=?', whereArgs: [id])).single[number],
        'new',
      );
      expect((await history.load()).last.id, second.id);
      expect((await journal.history()).every((e) => e.active), isTrue);
      await db.delete(table, where: 'id=?', whereArgs: [conflictId]);
      await manual('intermediate');
      await history.rewind(first, second.id);
      expect(
        (await db.query(table, where: 'id=?', whereArgs: [id])).single[number],
        'Old123',
      );
      expect((await history.load()).single.id, turn.id);
    });
  }
  test('分享的 GIF 仅在看图请求中转为 PNG，入账和回退保留原件', () async {
    final original = base64Decode(
      'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
    );
    final source = await File(
      p.join(root.path, '单据.GIF'),
    ).writeAsBytes(original);
    final images = RequestImages();
    expect(await images.add('1', source.path), isNull);
    final image = images.take().whereType<core.ImagePart>().single;
    expect(image.url, startsWith('data:image/png;base64,'));
    final draft = IntakeDraft(
      path: source.path,
      hash: await intakeDigest(source.path),
      name: '餐厅',
      number: '123',
      amountCents: 2000,
      isInvoice: false,
      date: date,
      mealType: MealTime.lunch,
      checked: true,
    );
    await journal.commit(await prepare([draft], withLinks: false));
    final entries = await journal.history();
    expect(p.extension(entries.single.path!), '.gif');
    expect(await File(entries.single.path!).readAsBytes(), original);
    await journal.change(entries, redo: false);
    final retained = (await journal.history()).single;
    expect(await File(retained.path!).readAsBytes(), original);
    expect(await source.readAsBytes(), original);
  });
  test('并发确认只写一次，独立解除、批次回退和离线重做同步文件', () async {
    expect(
      (await Future.wait([journal.commit(plan), journal.commit(plan)])).toSet(),
      {plan.batch},
    );
    final entries = await journal.history();
    expect(entries, hasLength(5));
    expect(await count('invoice_order_relations'), 2);
    await expectLater(journal.change([entries.last], redo: false), conflict);
    await journal.change([entries.first], redo: false);
    expect(await count('invoice_order_relations'), 1);
    final rest = (await journal.history()).where((e) => e.active).toList();
    await journal.change(rest, redo: false);
    expect(await count('orders'), 0);
    expect(await count('invoices'), 0);
    expect(await File(entries.last.path!).exists(), isFalse);
    expect(await File(drafts.first.path).exists(), isTrue);
    final undone = await journal.history();
    expect(await File(undone.last.path!).exists(), isTrue);
    await journal.change(undone, redo: true);
    expect(await count('orders'), 2);
    expect(await count('invoice_order_relations'), 2);
    expect(await intakeDigest(entries.last.path!), drafts.first.hash);
    expect(await File(undone.last.path!).exists(), isFalse);
  });
  test('单步预览只带必要的同批依赖，重做关联只恢复缺少的单据', () async {
    await journal.commit(plan);
    final entries = await journal.history();
    final row = entries.last;
    final undo = RewindSelection([row], entries, redo: false);
    expect(undo.blocked, isFalse);
    expect(undo.entries, hasLength(2));
    expect(undo.together.single.label, '发票 #1 关联订单 #1');
    final bill = entries.singleWhere((e) => e.kind == 'invoice');
    expect(
      RewindSelection([bill], entries, redo: false).together,
      hasLength(2),
    );
    await journal.change(undo.entries, redo: false);
    expect(await count('orders'), 1);
    expect(await count('invoices'), 1);
    expect(await count('invoice_order_relations'), 1);
    final now = await journal.history();
    final redo = RewindSelection(
      [now.singleWhere((e) => !e.active && e.kind == 'link')],
      now,
      redo: true,
    );
    expect(redo.blocked, isFalse);
    expect(redo.together.single.seq, row.seq);
    await journal.change(redo.entries, redo: true);
    expect(await count('orders'), 2);
    expect(await count('invoice_order_relations'), 2);
  });
  test('发票换了另一组订单后不能混入旧关联，撤掉新组后可逐步恢复同批合票', () async {
    await journal.commit(plan);
    final links = (await journal.history())
        .where((e) => e.kind == 'link')
        .toList();
    await journal.change(links, redo: false);
    final prior = (await journal.history()).where((e) => !e.active).toList();
    final replacement = JournalPlan(
      snapshot: await journal.snapshot(),
      branch: 'replacement',
      turn: 1,
      drafts: [await file(4, 5600)],
      selected: {
        1: PairChoice(
          [PairItem(-1, '门店', 5600, date)],
          100,
          false,
          0,
          false,
          0,
        ),
      },
    );
    await journal.commit(replacement);
    final history = await journal.history();
    final other = history.singleWhere((e) => e.kind == 'link' && e.active);
    final preview = RewindSelection([prior.first], history, redo: true);
    expect(preview.blocked, isTrue);
    expect(preview.entries, [prior.first]);
    expect(preview.occupied, [other]);
    await expectLater(journal.change(prior, redo: true), conflict);
    expect((await db.query('invoice_order_relations')).single['order_id'], 3);
    await journal.change([other], redo: false);
    final free = await journal.history();
    final both = free.where((e) => e.kind == 'link').toList();
    await expectLater(journal.change(both, redo: true), conflict);
    expect(await count('invoice_order_relations'), 0);
    for (final item in prior) {
      final scope = RewindSelection(
        [item],
        await journal.history(),
        redo: true,
      );
      expect(scope.blocked, isFalse);
      await journal.change([item], redo: true);
    }
    expect(
      (await db.query('invoice_order_relations')).map((row) => row['order_id']),
      unorderedEquals([1, 2]),
    );
  });

  test('后续批次只撤销发票与两条关联，保留第一轮订单和无关人工录入', () async {
    final orders = await prepare(drafts.take(2).toList(), withLinks: false);
    await journal.commit(orders);
    final bill = await prepare([drafts.last], turn: 2);
    await journal.commit(bill);
    await db.execute(
      "INSERT INTO orders(image_path,created_at,updated_at) VALUES ('other','a','a')",
    );
    final entries = await journal.history();
    final prior = entries.where((e) => e.turn == 1).toList();
    final scope = RewindSelection(prior, entries, redo: false);
    expect(scope.blocked, isTrue);
    expect(scope.external, hasLength(2));
    expect(scope.together, isEmpty);
    expect(scope.entries, prior);
    await expectLater(journal.change(prior, redo: false), conflict);
    await journal.change(
      entries.where((e) => e.turn == 2).toList(),
      redo: false,
    );
    expect(await count('orders'), 3);
    expect(await count('invoices'), 0);
    await journal.change(prior, redo: false);
    expect((await db.query('orders')).single['image_path'], 'other');
  });
  test('人工修改还原原值也使旧回执失效，整批无部分撤销', () async {
    await journal.commit(plan);
    final entries = await journal.history();
    for (final n in ['临时名', '门店']) {
      await db.update('orders', {'shop_name': n}, where: 'id=1');
    }
    final fresh = await journal.history();
    final scope = RewindSelection(fresh, fresh, redo: false);
    expect(scope.blocked, isTrue);
    expect(
      scope.protected.map((e) => e.kind),
      unorderedEquals(['order', 'link']),
    );
    await expectLater(journal.change(entries, redo: false), conflict);
    expect(await count('orders'), 2);
    expect(await count('invoice_order_relations'), 2);
    expect((await journal.history()).every((e) => e.active), isTrue);
    expect(await File(entries.last.path!).exists(), isTrue);
  });
  test('准备后附件改动、停止、事务中断均不留下活动文件或回执', () async {
    await expectLater(journal.commit(plan, cancelled: () => true), conflict);
    await db.execute(
      "CREATE TRIGGER fail_late BEFORE INSERT ON invoice_order_relations BEGIN SELECT RAISE(ABORT,'test'); END",
    );
    await expectLater(journal.commit(plan), throwsA(isA<DatabaseException>()));
    expect(await count('orders'), 0);
    expect(await journal.history(), isEmpty);
    expect(
      await Directory(p.join(root.path, 'receipt_images')).list().length,
      0,
    );
    await File(drafts.first.path).writeAsString('changed');
    await expectLater(journal.commit(plan), conflict);
    expect(await count('invoices'), 0);
  });
  test('还原更换账本后，相同主键不能重放旧授权或回退', () async {
    await journal.commit(plan);
    final old = await journal.history();
    final next = await prepare([await file(5, 1990)], withLinks: false);
    await db.transaction(AssistantSchema.reset);
    await expectLater(journal.commit(next), conflict);
    await expectLater(journal.change(old, redo: false), conflict);
    expect(await count('orders'), 2);
    expect(await journal.history(), isEmpty);
  });
  test('重做与普通查重使用同一单号和日期规范，替代单据不会被覆盖', () async {
    await journal.commit(plan);
    await journal.change(await journal.history(), redo: false);
    final prior = await journal.history();
    final id = await db.insert('orders', {
      'image_path': 'alternative',
      'order_number': '00 01 ',
      'created_at': 'a',
      'updated_at': 'b',
    });
    await expectLater(journal.change(prior, redo: true), conflict);
    await db.update(
      'orders',
      {
        'order_number': 'other',
        'shop_name': '门 店',
        'order_date': '2026-12-11 00:30:00',
        'amount': 26.80,
      },
      where: 'id=?',
      whereArgs: [id],
    );
    await expectLater(journal.change(prior, redo: true), conflict);
    expect(await count('orders'), 1);
    expect(await count('invoices'), 0);
    expect((await journal.history()).every((e) => !e.active), isTrue);
  });

  test('两个已撤销批次重用同一原件时不能被一起重做，仍可单独恢复', () async {
    for (final bill in [false, true]) {
      final row = bill
          ? drafts.last.copyWith(
              path: drafts.first.path,
              hash: drafts.first.hash,
            )
          : drafts.first;
      await journal.commit(await prepare([row], withLinks: false));
      await journal.change(
        (await journal.history()).where((e) => e.active).toList(),
        redo: false,
      );
    }
    final all = await journal.history();
    await expectLater(journal.change(all, redo: true), conflict);
    expect(await count('orders'), 0);
    expect(await count('invoices'), 0);
    await journal.change([all.first], redo: true);
    await expectLater(journal.change([all.last], redo: true), conflict);
    expect(await count('orders'), 0);
    expect(await count('invoices'), 1);
  });

  test('同一原件不能重复入库，原件丢失不得重做，过期仅回收失效历史', () async {
    await journal.commit(plan);
    final again = await prepare(drafts);
    await expectLater(journal.commit(again), conflict);
    await journal.change(await journal.history(), redo: false);
    final undone = await journal.history();
    await File(undone.last.path!).delete();
    await expectLater(journal.change(undone, redo: true), conflict);
    expect(await count('orders'), 0);
    final later = AssistantJournal(
      database: db,
      directory: root,
      clock: () => DateTime.now().add(const Duration(days: 31)),
    );
    expect(await later.history(), isEmpty);
    expect(await File(undone[2].path!).exists(), isFalse);
  });
}
