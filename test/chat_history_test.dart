import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';

void main() {
  late Database db;
  late Directory root;
  late ChatHistory chat;
  bool active() => false;
  setUp(() async {
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys=ON');
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    root = await Directory.systemTemp.createTemp('rt_chat_');
    chat = ChatHistory(AssistantJournal(database: db, directory: root));
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  Future<ChatEntry> insert(int i, {bool bill = false}) async {
    final f = await File('${root.path}/$i.png').writeAsString('test$i');
    return chat.create(
      IntakeDraft(
        path: f.path,
        isInvoice: bill,
        amountCents: i * 100,
        number: '$i',
        name: '店 $i',
        date: DateTime(2026, 1, 4),
        mealType: bill ? null : MealTime.dinner,
        checked: true,
        hash: await intakeDigest(f.path),
      ),
      bill ? 'add_invoice' : 'add_order',
      {},
      1,
      active,
    );
  }

  test('以写入为回滚点，跨重启逆序恢复金额、合开及文件，不清掉更早的对话', () async {
    await chat.append('user', '处理单据');
    final earlier = await insert(1);
    final point = await insert(2);
    await insert(3, bill: true);
    final args = {
      'invoice_id': 1,
      'order_ids': [1, 2],
    };
    await chat.relate(args, 1, active, unlink: false);
    await chat.edit({'kind': 'order', 'id': 1}, {'amount': 9.0}, 1, active);
    await chat.relate(args, 1, active, unlink: true);
    final last = await chat.append('assistant', '完成');
    expect((await db.query('orders')).first['amount'], 9.0);
    final reload = ChatHistory(chat.journal);
    expect((await reload.load()).last.body, '完成');
    await reload.rewind(point, last.id);
    expect((await reload.load()).last.id, earlier.id);
    expect((await db.query('orders')).single['amount'], 1.0);
    expect(await db.query('invoices'), isEmpty);
    expect(await db.query('invoice_order_relations'), isEmpty);
    expect((await chat.journal.history()).where((e) => e.active), hasLength(1));
  });
  test('查询不能截断聊天，也不能借用后续写入的批次回滚', () async {
    final query = await chat.append('tool', '查询');
    await expectLater(
      chat.rewind(query, query.id),
      throwsA(isA<JournalConflict>()),
    );
    final write = await insert(1);
    final wrongBatch = ChatEntry(
      query.id,
      query.time,
      query.kind,
      query.body,
      query.data,
      write.batch,
    );
    for (final point in [query, wrongBatch]) {
      await expectLater(
        chat.rewind(point, write.id),
        throwsA(isA<JournalConflict>()),
      );
    }
    expect(await chat.load(), hasLength(2));
    expect(await db.query('orders'), hasLength(1));
  });
  test('写入回滚保护手改和新消息，失败时整段保留', () async {
    await chat.append('tool', '查询');
    final point = await insert(1);
    final last = await insert(2);
    await expectLater(
      chat.rewind(point, point.id),
      throwsA(isA<JournalConflict>()),
    );
    await db.update('orders', {'amount': 16.0}, where: 'id=1');
    await expectLater(
      chat.rewind(point, last.id),
      throwsA(isA<JournalConflict>()),
    );
    expect(await chat.load(), hasLength(3));
    expect(await db.query('orders'), hasLength(2));
    await db.transaction(AssistantSchema.reset);
    expect(await chat.load(), isEmpty);
  });
  test('合开部分失败时整次不写入，也不生成成功的工具消息', () async {
    await insert(1);
    await insert(2, bill: true);
    await expectLater(
      chat.relate(
        {
          'invoice_id': 1,
          'order_ids': [1, 99],
        },
        1,
        active,
        unlink: false,
      ),
      throwsA(isA<JournalConflict>()),
    );
    expect(await db.query('invoice_order_relations'), isEmpty);
    expect(await chat.load(), hasLength(2));
  });
}
