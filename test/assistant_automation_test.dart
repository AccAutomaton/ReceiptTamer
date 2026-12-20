import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/intake_parser.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/learning.dart';
import 'package:receipt_tamer/application/assistant/pair_review.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _LocalDocuments extends IntakeReader {
  final ready = Completer<void>(), release = Completer<void>();
  @override
  Future<IntakeDraft> read(AssistantAttachment file) async {
    if (!ready.isCompleted) ready.complete();
    await release.future;
    return const IntakeParser().parse(
      path: file.path,
      hash: await intakeDigest(file.path),
      text: await File(file.path).readAsString(),
    );
  }

  @override
  Future<List<IntakeDraft>> check(
    List<IntakeDraft> drafts, {
    bool Function()? stopped,
  }) => IntakeDuplicates().check(
    drafts,
    orders: [],
    invoices: [],
    stopped: stopped,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Database db;
  late AssistantJournal journal;
  late AssistantLearning learning;
  int batch = 0;
  setUp(() async {
    sqfliteFfiInit();
    root = await Directory.systemTemp.createTemp('rt_automation_');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys=ON');
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    journal = AssistantJournal(database: db, directory: root);
    learning = AssistantLearning(database: db);
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<IntakeDraft> local(String text, String id) async {
    final file = await File(p.join(root.path, '$id.png')).writeAsString(text);
    return const IntakeParser()
        .parse(path: file.path, hash: await intakeDigest(file.path), text: text)
        .copyWith(checked: true);
  }

  Future<List<IntakeDraft>> group(int age, {bool competitor = false}) async {
    final day = DateTime.now()
        .subtract(Duration(days: age + 1))
        .toIso8601String()
        .split('T')
        .first;
    return [
      await local('商家名称 小吃店\n下单时间 $day 12:30\n实付金额 26.80\n实付配送费 2.00', 'a$age'),
      await local('商家名称 小吃店\n下单时间 $day 13:00\n实付金额 33.20\n实付配送费 3.00', 'b$age'),
      await local('销售方名称 餐饮公司\n开票日期 $day\n价税合计 55.00', 'i$age'),
      if (competitor)
        await local('商家名称 小吃店\n下单时间 $day 13:10\n实付金额 55\n可开票金额 55', 'c$age'),
    ];
  }

  Future<AutoReceipt?> save(
    List<IntakeDraft> rows, {
    String request = '',
  }) async => journal.saveLocal(
    ledger: (await journal.snapshot()).ledger,
    branch: 'chat',
    turn: ++batch,
    batch: 'receipt$batch',
    request: request,
    drafts: rows,
    cancelled: () => false,
  );
  Future<void> select(LinkBatch review) async {
    final snapshot = await journal.snapshot();
    final choice = (await journal.savedPreview(review)).single;
    await journal.commit(
      JournalPlan(
        snapshot: snapshot,
        branch: 'chat',
        turn: ++batch,
        drafts: const [],
        selected: {choice.invoice.key: choice.choices.single},
        reviewBatch: review.id,
      ),
    );
  }

  test('撤销订单暂存逐笔金额依据，重做恢复，清除学习后旧预览也不能恢复依据', () async {
    await learning.setAutoSave(true);
    final docs = (await group(1)).take(2).toList();
    await save(docs);
    final before = await db.query('assistant_order_basis', orderBy: 'order_id');
    expect(before, hasLength(2));
    await journal.change(await journal.history(), redo: false);
    expect(await db.query('assistant_order_basis'), isEmpty);
    expect(await db.query('assistant_replay_basis'), hasLength(2));
    expect((await learning.load()).hasLearning, isTrue);
    final inactive = await journal.history();
    await journal.change(inactive, redo: true);
    expect(
      await db.query('assistant_order_basis', orderBy: 'order_id'),
      before,
    );
    expect(await db.query('assistant_replay_basis'), isEmpty);
    await journal.change(await journal.history(), redo: false);
    final shown = await journal.history();
    await learning.clear();
    expect((await learning.load()).hasLearning, isFalse);
    await journal.change(shown, redo: true);
    expect(await db.query('orders'), hasLength(2));
    expect(await db.query('assistant_order_basis'), isEmpty);
  });

  test('单据回执到期后同步移除待重做依据，已生效订单不受影响', () async {
    await learning.setAutoSave(true);
    await save((await group(1)).take(2).toList());
    await journal.change([(await journal.history()).first], redo: false);
    expect(await db.query('assistant_replay_basis'), hasLength(1));
    final later = AssistantJournal(
      database: db,
      directory: root,
      clock: () => DateTime.now().add(const Duration(days: 31)),
    );
    await later.reconcile();
    expect(await db.query('assistant_replay_basis'), isEmpty);
    expect(await db.query('assistant_order_basis'), hasLength(1));
  });

  test('自动保存被关闭、请求含糊或只读时不写，发票原文无法提升权限', () async {
    final docs = await group(0);
    expect(await journal.autoSaveEnabled(), isFalse);
    await expectLater(save(docs), throwsA(isA<JournalConflict>()));
    await learning.setAutoSave(true);
    for (final request in ['只查重', '先存票', '帮忙看一下', '保存，先别入库', '先看看', '不保存']) {
      expect(await save(docs, request: request), isNull);
    }
    expect(await save([docs.first.copyWith(source: '模型')]), isNull);
    expect(await save([docs.first.copyWith(name: '')]), isNull);
    expect(await save([docs.first.copyWith(billableCents: 123)]), isNull);
    expect(await journal.history(), isEmpty);
    expect(await db.query('orders'), isEmpty);
  });

  test('后补两单触发既有发票提醒，缺一单收起，重做仅恢复仍可匹配且未移除的提醒', () async {
    final rows = await group(1);
    await journal.commit(
      JournalPlan(
        snapshot: await journal.snapshot(),
        branch: 'a',
        turn: 1,
        drafts: [rows.last],
        selected: const {},
      ),
    );
    await learning.setAutoSave(true);
    final created = await save(rows.take(2).toList());
    final prior = (await journal.pendingLinks()).single;
    expect(prior.id, created!.batch);
    Future<void> change(bool redo) async {
      final second = (await journal.history()).first;
      expect(second.kind, 'order');
      await journal.change([second], redo: redo);
    }

    await change(false);
    expect(await journal.pendingLinks(), isEmpty);
    expect(await db.query('invoices'), hasLength(1));
    await change(true);
    expect((await journal.pendingLinks()).single.id, prior.id);
    await journal.dismissLinks(prior);
    await change(false);
    await change(true);
    expect(await journal.pendingLinks(), isEmpty);
  });

  test('补单被另一张票占用时暂停旧提醒，拆开合票到最后一单才恢复', () async {
    final rows = await group(1);
    await journal.commit(
      JournalPlan(
        snapshot: await journal.snapshot(),
        branch: 'manual',
        turn: 1,
        drafts: [rows.last],
        selected: const {},
      ),
    );
    await learning.setAutoSave(true);
    final other = await save([
      await local(
        '销售方名称 商贸分店\n开票日期 ${rows.last.date!.toIso8601String().split('T').first}\n价税合计 54.70',
        'other',
      ),
    ]);
    final source = await save(rows.take(2).toList());
    final pending = await journal.pendingLinks();
    final old = pending.singleWhere((b) => b.id == source!.batch);
    final bill = pending.singleWhere((b) => b.id == other!.batch);
    await select(bill);
    expect(await journal.pendingLinks(), isEmpty);
    await expectLater(
      journal.dismissLinks(old),
      throwsA(isA<JournalConflict>()),
    );
    Future<void> step(bool redo) async {
      final link = (await journal.history()).firstWhere(
        (e) => e.kind == 'link' && e.active != redo,
      );
      await journal.change([link], redo: redo);
    }

    await step(false);
    expect(await journal.pendingLinks(), isEmpty);
    await step(false);
    expect(
      (await journal.pendingLinks()).map((b) => b.id),
      unorderedEquals([bill.id, old.id]),
    );
    await step(true);
    expect(await journal.pendingLinks(), isEmpty);
    await step(true);
    await step(false);
    await step(false);
    await journal.dismissLinks(old);
    await step(true);
    await step(false);
    expect((await journal.pendingLinks()).single.id, bill.id);
  });

  test('手动占用或删除补单时收起已失去候选的提醒，原始发票任务仍可核对', () async {
    final rows = await group(1);
    await journal.commit(
      JournalPlan(
        snapshot: await journal.snapshot(),
        branch: 'old',
        turn: 1,
        drafts: [rows.last],
        selected: const {},
      ),
    );
    await learning.setAutoSave(true);
    final added = await save(rows.take(2).toList());
    final other = await save([(await group(2)).last]);
    final both = await journal.pendingLinks();
    expect(both, hasLength(2));
    final current = both.singleWhere((b) => b.id == other!.batch);
    final older = both.singleWhere((b) => b.id == added!.batch);
    final order = (await db.query('orders')).first['id'];
    await db.insert('invoice_order_relations', {
      'invoice_id': current.invoiceIds.single,
      'order_id': order,
    });
    await expectLater(
      journal.savedPreview(older),
      throwsA(isA<JournalConflict>()),
    );
    expect(await journal.pendingLinks(), isEmpty);
    await db.delete('invoice_order_relations');
    expect(await journal.pendingLinks(), hasLength(2));
    await db.delete('orders', where: 'id=?', whereArgs: [order]);
    expect((await journal.pendingLinks()).single.id, current.id);
  });

  test('后补订单不能挪动原有发票提醒，撤销全部补单也不清理旧批次', () async {
    await learning.setAutoSave(true);
    final rows = await group(1);
    final first = await save([rows.last]);
    final second = await save(rows.take(2).toList());
    expect((await journal.pendingLinks()).single.id, first!.batch);
    final orders = (await journal.history())
        .where((e) => e.batch == second!.batch)
        .toList();
    await journal.change(orders, redo: false);
    expect((await journal.pendingLinks()).single.id, first.batch);
    await journal.change(
      (await journal.history()).where((e) => !e.active).toList(),
      redo: true,
    );
    expect((await journal.pendingLinks()).single.id, first.batch);
  });

  test('撤销再重做发票恢复同一条关联提醒，手动移除后不再出现', () async {
    await learning.setAutoSave(true);
    await save([(await group(0)).last]);
    final initial = (await journal.pendingLinks()).single;
    Future<void> replay(bool redo) async {
      await journal.change(await journal.history(), redo: redo);
    }

    await replay(false);
    expect(await journal.pendingLinks(), isEmpty);
    await replay(true);
    final returned = (await journal.pendingLinks()).single;
    expect(returned.id, initial.id);
    expect(returned.invoices, initial.invoices);
    await journal.dismissLinks(returned);
    await replay(false);
    await replay(true);
    expect(await journal.pendingLinks(), isEmpty);
  });

  test('合开发票撤到最后一条关联才恢复提醒，重做收起，显式移除不会复活', () async {
    await learning.setAutoSave(true);
    await save(await group(1));
    final initial = (await journal.pendingLinks()).single;
    await select(initial);
    Future<void> step(bool redo) async {
      final entry = (await journal.history()).firstWhere(
        (e) => e.kind == 'link' && e.active != redo,
      );
      await journal.change([entry], redo: redo);
    }

    await step(false);
    expect(await journal.pendingLinks(), isEmpty);
    await step(false);
    expect((await journal.pendingLinks()).single.invoices, initial.invoices);
    await step(true);
    expect(await journal.pendingLinks(), isEmpty);
    await step(true);
    await step(false);
    await step(false);
    await journal.dismissLinks((await journal.pendingLinks()).single);
    await step(true);
    await step(false);
    expect(await journal.pendingLinks(), isEmpty);
  });

  test('移除提醒只作用于核对过的发票。改名、新增或改批次后旧确认失效', () async {
    await learning.setAutoSave(true);
    final bill = (await group(3)).last;
    final other = (await group(2)).last;
    await save([bill]);
    final first = (await journal.pendingLinks()).single;
    final id = first.invoiceIds.single;
    expect(first.invoices[id]!.totalAmount, 55.0);
    await db.update(
      'invoices',
      {'seller_name': '更新后的抬头'},
      where: 'id=?',
      whereArgs: [id],
    );
    await expectLater(
      journal.savedPreview(first),
      throwsA(isA<JournalConflict>()),
    );
    await expectLater(
      journal.dismissLinks(first),
      throwsA(isA<JournalConflict>()),
    );
    final current = (await journal.pendingLinks()).single;
    await save([other]);
    final newer = (await journal.pendingLinks()).firstWhere(
      (r) => r.id != current.id,
    );
    await db.update(
      'assistant_pending_links',
      {'batch': current.id},
      where: 'batch=?',
      whereArgs: [newer.id],
    );
    await expectLater(
      journal.dismissLinks(current),
      throwsA(isA<JournalConflict>()),
    );
    await expectLater(
      journal.dismissLinks(newer),
      throwsA(isA<JournalConflict>()),
    );
    final both = (await journal.pendingLinks()).single;
    expect(both.invoiceIds, hasLength(2));
    await journal.dismissLinks(both);
    expect(await journal.pendingLinks(), isEmpty);
    expect(await db.query('invoices'), hasLength(2));
  });

  test('五份附件只写两单一票，重复和缺失留待核对，合开关联可独立确认与撤销', () async {
    await learning.setAutoSave(true);
    final rows = await group(0);
    final copy = await File(
      rows.first.path,
    ).copy(p.join(root.path, 'copy.png'));
    final missing = await local('商家名称 小吃店\n下单时间 2024-01-18 13:30', 'missing');
    final checked = await IntakeDuplicates().check(
      [...rows, rows.first.copyWith(path: copy.path), missing],
      orders: [],
      invoices: [],
    );
    final receipt = await save(checked);
    expect(receipt!.consumed, equals(rows.map((d) => d.path).toSet()));
    expect(receipt.review, isTrue);
    expect(await db.query('orders'), hasLength(2));
    expect(await db.query('invoices'), hasLength(1));
    expect(await db.query('invoice_order_relations'), isEmpty);
    final review = (await journal.pendingLinks()).single;
    final preview = (await journal.savedPreview(review)).single;
    expect(preview.choices.single.gap, 500);
    expect(preview.choices.single.evidence, isTrue);
    await select(review);
    expect(await journal.pendingLinks(), isEmpty);
    expect(await db.query('invoice_order_relations'), hasLength(2));
    final seller = (await learning.load()).sellers.single;
    expect(seller.samples, 1);
    expect(
      seller.history.single.orders.map((o) => o.delivery),
      unorderedEquals([200, 300]),
    );
    final changes = (await journal.history())
        .where((e) => e.kind == 'link')
        .toList();
    await journal.change(changes, redo: false);
    expect(await db.query('invoice_order_relations'), isEmpty);
    expect(await db.query('orders'), hasLength(2));
    await expectLater(
      journal.change(changes, redo: true),
      throwsA(isA<JournalConflict>()),
    );
    final undone = (await journal.history()).where((e) => !e.active).toList();
    await journal.change(undone, redo: true);
    expect(await db.query('invoice_order_relations'), hasLength(2));
    expect((await learning.load()).sellers.single.samples, 0);
  });

  test('按店授权只用于验证过的整组，自动写入不增加样本，出现单开竞争回到人工', () async {
    for (var i = 12; i > 2; i--) {
      final rows = await group(i);
      final preview = (await PairReview(database: db).preview(rows)).single;
      expect(preview.ambiguous, isFalse);
      await journal.commit(
        JournalPlan(
          snapshot: await journal.snapshot(),
          branch: 'chat',
          turn: ++batch,
          drafts: rows,
          selected: {-3: preview.choices.single},
          reviewed: true,
        ),
      );
    }
    final seller = (await learning.load()).sellers.single;
    expect(seller.samples, 10);
    expect(seller.eligible, isTrue, reason: seller.reason);
    expect(seller.enabled, isFalse);
    await learning.enable(seller, true);
    expect(await journal.autoSaveEnabled(), isFalse);
    await learning.setAutoSave(true);
    final first = await save(await group(2));
    expect(first!.links, 2);
    expect(first.review, isFalse);
    expect((await learning.load()).sellers.single.samples, 10);
    final second = await save(await group(1, competitor: true));
    expect(second!.links, 0);
    final check = (await journal.pendingLinks()).single;
    final options = (await journal.savedPreview(check)).single.choices;
    expect(options.map((c) => c.orders.length), containsAll([1, 2]));
    await journal.dismissLinks(check);
    expect(await journal.pendingLinks(), isEmpty);
    expect(await db.query('invoices'), hasLength(12));
    final link = (await journal.history()).firstWhere(
      (e) => e.batch == first.batch && e.kind == 'link',
    );
    await journal.change([link], redo: false);
    expect((await learning.load()).sellers.single.enabled, isFalse);
  });
  test('本次先核对优先于自动保存，限制不会影响下一批', () async {
    await learning.setAutoSave(true);
    final reader = _LocalDocuments()..release.complete();
    final hub = TaskHub(
      reader: reader,
      journal: journal,
      store: TaskStore(directory: root),
    );
    addTearDown(hub.dispose);
    await hub.refreshSettings();
    Future<AssistantTask> run(int i, bool allow) async => hub.submit(
      files: [AssistantAttachment((await group(i)).first.path)],
      request: '入库',
      branch: 'chat',
      turn: i,
      allowAutoSave: allow,
      onReady: (_) {},
    );
    expect((await run(1, false)).phase, 'waiting');
    expect(await journal.history(), isEmpty);
    expect(hub.autoSave, isTrue);
    expect((await run(2, true)).phase, 'completed');
    expect(await journal.history(), hasLength(1));
    expect(hub.pending.single.request, '入库');
  });

  test('离开页面再查看同一批次只保存一次，重启后只剩待核对的原件和发票', () async {
    await learning.setAutoSave(true);
    final reader = _LocalDocuments();
    final store = TaskStore(directory: root);
    final hub = TaskHub(reader: reader, journal: journal, store: store);
    addTearDown(hub.dispose);
    await hub.refreshSettings();
    final docs = await group(0);
    final copy = await File(
      docs.first.path,
    ).copy(p.join(root.path, 'same.png'));
    final files = [
      for (final d in docs) AssistantAttachment(d.path),
      AssistantAttachment(copy.path),
    ];
    final receipts = <AutoReceipt>[];
    final job = hub.submit(
      files: files,
      branch: 'chat',
      turn: 1,
      request: '',
      onReady: (_) {},
      onSaved: receipts.add,
    );
    await reader.ready.future;
    final same = hub.submit(
      files: const [],
      branch: 'chat',
      turn: 1,
      request: '',
      resume: hub.pending.single,
      onReady: (_) {},
      onSaved: receipts.add,
    );
    reader.release.complete();
    expect((await job).phase, 'completed');
    expect((await same).phase, 'completed');
    expect(receipts.single.consumed, hasLength(3));
    final restored = TaskHub(journal: journal, store: store, reader: reader);
    addTearDown(restored.dispose);
    await restored.refreshSettings();
    await restored.refresh();
    expect(restored.pending.single.files, hasLength(1));
    expect(restored.links.single.invoiceIds, hasLength(1));
    expect(
      (await restored.submit(
        files: const [],
        branch: 'chat',
        turn: 2,
        request: '',
        resume: restored.pending.single,
        onReady: (_) {},
        onSaved: receipts.add,
      )).phase,
      'waiting',
    );
    expect(receipts, hasLength(1));
    expect(await journal.history(), hasLength(3));
  });

  test('读取期间关闭自动保存时只保留草稿', () async {
    await learning.setAutoSave(true);
    final reader = _LocalDocuments();
    final hub = TaskHub(
      reader: reader,
      journal: journal,
      store: TaskStore(directory: root),
    );
    addTearDown(hub.dispose);
    await hub.refreshSettings();
    final docs = await group(0);
    final job = hub.submit(
      files: [AssistantAttachment(docs.first.path)],
      branch: 'chat',
      turn: 1,
      request: '',
      onReady: (_) {},
    );
    await reader.ready.future;
    await learning.setAutoSave(false);
    reader.release.complete();
    expect((await job).phase, 'waiting');
    expect(await journal.history(), isEmpty);
    expect(hub.pending, hasLength(1));
  });
}
