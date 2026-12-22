import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/harness_session.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import 'support/chat_fakes.dart';

void main() {
  late Database db;
  late Directory dir;
  late AssistantJournal journal;
  late ChatHistory history;
  late ChatModel model;
  late HarnessSession session;

  Future<void> restart() async {
    session.dispose();
    session = HarnessSession(model, journal);
    await session.ready;
    expect(session.issue, isNull);
  }

  Future<ChatData> runtime() async =>
      (await db.query('assistant_runtime')).single;
  Future<void> seed() async {
    const fields = {
      'image_path': 'sample.jpg',
      'created_at': '2026-07-01',
      'updated_at': '2026-07-01',
    };
    for (final n in [1, 2]) {
      await db.insert('orders', {
        ...fields,
        'shop_name': '青禾 $n',
        'order_date': '2026-07-01',
        'amount': 26.50,
      });
    }
    await db.insert('invoices', {
      ...fields,
      'seller_name': '禾田餐饮',
      'invoice_date': '2026-07-02',
      'total_amount': 50.0,
    });
  }

  const first = {
    'invoice_id': 1,
    'order_ids': [1],
  };
  const second = {
    'invoice_id': 1,
    'order_ids': [2],
  };
  setUp(() async {
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    dir = await Directory.systemTemp.createTemp('rt_state_');
    journal = AssistantJournal(database: db, directory: dir);
    history = ChatHistory(journal);
    model = ChatModel();
    session = HarnessSession(model, journal);
    await session.ready;
  });
  tearDown(() async {
    session.dispose();
    model.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('重启复用原生调用和结果，只增量追加新问题，快照不包含原图、系统指令或日志', () async {
    model.batch([
      ('orders_search', <String, dynamic>{'name': '青禾'}),
    ]);
    await session.send('第一问', []);
    final saved = await runtime();
    final raw = saved['snapshot'] as String;
    expect(raw, isNot(contains('你是 ReceiptTamer')));
    expect(raw, isNot(contains('base64,')));
    expect(saved['cursor'], session.entries.last.id);
    expect(saved['status'], 'complete');
    final store = await ChatAgentStorage.open(history);
    expect(await store.exist(store.sessionId), isTrue);
    expect(jsonDecode(raw)['sessionId'], store.sessionId);
    await restart();
    expect(model.requests, hasLength(2));
    await session.send('第二问', []);
    final messages = model.requests.last;
    expect(messages.where((m) => m['role'] == 'user'), hasLength(2));
    final tools = messages.where((m) => m['role'] == 'tool');
    expect(tools.single['tool_call_id'], 'call_0_0');
    expect(
      jsonDecode((await runtime())['snapshot'])['sessionId'],
      store.sessionId,
    );
    expect(
      (await runtime())['revision'],
      greaterThan(saved['revision'] as int),
    );
    await expectLater(store.delete('old'), completes);
    final newer = await ChatAgentStorage.open(history);
    expect(await newer.exist(newer.sessionId), isTrue);
    await newer.delete(newer.sessionId);
    expect(await newer.exist(newer.sessionId), isFalse);
    expect((await history.load()).length, 5);
  });

  test('老库按摘要 through 导入，快照损坏或版本不兼容时恢复事实，截断后的历史无法重新进入模型', () async {
    final old = await history.append('user', '已由摘要覆盖');
    await history.append('assistant', '保留的原文');
    await history.append('summary', '上下文已自动压缩', {
      'through': old.id,
      'summary': '旧版摘要',
    });
    await db.execute('DROP TABLE assistant_runtime');
    await AssistantSchema.install(db);
    for (final data in [
      <String, dynamic>{},
      {'snapshot': 'broken'},
      {'format': 'future'},
    ]) {
      if (data.isNotEmpty) await db.update('assistant_runtime', data);
      await session.send('继续', []);
      final prompt = jsonEncode(model.requests.last);
      expect(prompt, contains('旧版摘要'));
      expect(prompt, contains('保留的原文'));
      expect(prompt, isNot(contains('已由摘要覆盖')));
    }
  });

  test('跨手动清除回滚保留更早的单据，但不重开旧附件与上下文，拒绝晚到快照', () async {
    await seed();
    final fileId = const Uuid().v4();
    final user = await history.append('user', '过期委托', {
      'files': [
        {'file_id': fileId, 'name': '老附件', 'text': '旧文字'},
      ],
    });
    await history.relate(first, user.id, () => false, unlink: false);
    final point = await history.relate(
      second,
      user.id,
      () => false,
      unlink: false,
    );
    expect(await history.attachment(fileId), isNotNull);
    await session.send('上次情况', []);
    final store = await ChatAgentStorage.open(history);
    final state = await store.loadOrCreate(store.sessionId, null);
    await session.clearContext();
    await session.send('新上下文', []);
    await session.rewind(point, session.entries.last.id);
    expect((await db.query('invoice_order_relations')).single['order_id'], 1);
    expect(await history.attachment(fileId), isNull);
    expect((await history.load()).first.files.single['file_id'], fileId);
    await expectLater(store.save(state), throwsA(isA<JournalConflict>()));
    await restart();
    await session.send('新问题', []);
    expect(jsonEncode(model.requests.last), isNot(contains('老附件')));
    expect(jsonEncode(model.requests.last), isNot(contains('过期委托')));
    expect(model.requests.last.where((m) => m['role'] == 'user'), hasLength(1));
  });

  test('写入已提交、状态尚未保存时进程退出，仅提示一次中断，下一轮不会重放工具', () async {
    await seed();
    final store = await ChatAgentStorage.open(history);
    final user = await store.append('user', '执行关联', {});
    final point = await history.relate(
      first,
      user.id,
      () => false,
      unlink: false,
    );
    await db.update('assistant_runtime', {'owner': 'previous process'});
    await restart();
    await restart();
    expect(model.requests, isEmpty);
    expect(
      session.entries.where((e) => e.kind == 'error').single.body,
      contains('中断'),
    );
    expect(session.entries.where((e) => e.hasLedgerChange), hasLength(1));
    await session.send('已经做了什么', []);
    final prompt = jsonEncode(model.requests.single);
    expect(prompt, contains('已关联'));
    expect(prompt, isNot(contains('tool_calls')));
    expect(await db.query('invoice_order_relations'), hasLength(1));
    await session.rewind(point, session.entries.last.id);
    expect(await db.query('invoice_order_relations'), isEmpty);
  });

  test('快照写入失败不覆盖成功回执，批内业务冲突只保留已提交的写入', () async {
    await seed();
    await db.execute(
      """CREATE TRIGGER fail_snapshot BEFORE UPDATE OF snapshot ON assistant_runtime
      BEGIN SELECT RAISE(ABORT,'storage full'); END""",
    );
    model.batch([('link_orders', first), ('link_orders', first)]);
    await session.send('关联订单', []);
    expect(session.entries.last.kind, 'assistant');
    expect(session.entries.where((e) => e.hasLedgerChange), hasLength(1));
    expect(
      session.entries.where((e) => e.isTool).last.data['result']['error'],
      contains('已有关联'),
    );
    await db.execute('DROP TRIGGER fail_snapshot');
    await restart();
    await session.send('已关联几笔', []);
    expect(jsonEncode(model.requests.last), contains('已关联 1 笔'));
    expect((await runtime())['status'], 'complete');
    expect(await db.query('invoice_order_relations'), hasLength(1));
  });

  test('同批第二笔结构无效时第一笔也不执行，合法批次逐笔提交、回滚到中间不保留悬空调用', () async {
    await seed();
    model.batch([
      ('link_orders', first),
      (
        'link_orders',
        {
          'invoice_id': 1,
          'order_ids': [0],
        },
      ),
    ]);
    await session.send('第一次', []);
    expect(await db.query('invoice_order_relations'), isEmpty);
    expect(session.entries.last.kind, 'error');
    model.batch([('link_orders', first), ('link_orders', second)]);
    await session.send('第二次', []);
    final writes = session.entries.where((e) => e.hasLedgerChange);
    expect(writes, hasLength(2));
    await session.rewind(writes.last, session.entries.last.id);
    await restart();
    await session.send('上次还有哪些', []);
    expect(jsonEncode(model.requests.last), isNot(contains('第二次')));
    expect(jsonEncode(model.requests.last), contains('已回滚'));
    expect(jsonEncode(model.requests.last), isNot(contains('tool_calls')));
    expect((await db.query('invoice_order_relations')).single['order_id'], 1);
  });
}
