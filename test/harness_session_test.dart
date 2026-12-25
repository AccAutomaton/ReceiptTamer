import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/harness_session.dart';
import 'package:receipt_tamer/application/assistant/harness_tools.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/chat_fakes.dart' show fakeCompletion;
import 'support/deepseek_fakes.dart';

class _Model extends DeepSeekAdapter {
  @override
  Future<void Function(Object?)> chatContentGuard(String id) async => (_) {};
  final prompts = <List<Map<String, Object?>>>[];
  final replies = <Map<String, dynamic> Function(String)>[];
  int summaries = 0;
  @override
  Future<DeepSeekAccount> account() async =>
      const DeepSeekAccount(connectionId: 'test');
  @override
  Future<ChatData> sendAgentRequest(
    String id,
    ChatData body,
    Future<void> cancelSignal, {
    bool summary = false,
    void Function(ChatData)? emit,
  }) async {
    final messages = (body['messages'] as List).cast<Map<String, Object?>>();
    if (summary) {
      summaries++;
      return fakeCompletion({'content': '曾经处理过一张发票'});
    }
    prompts.add(messages);
    return fakeCompletion(
      replies.isEmpty
          ? {'content': '完成'}
          : replies.removeAt(0)(jsonEncode(messages)),
    );
  }

  void tool(String name, ChatData Function(String) args) {
    replies.add(
      (prompt) => {
        'tool_calls': [
          {
            'id': 'call_${prompts.length}',
            'type': 'function',
            'function': {'name': name, 'arguments': jsonEncode(args(prompt))},
          },
        ],
      },
    );
  }
}

class _Reader extends IntakeReader {
  _Reader({
    this.evidence = '青禾小馆 实付 26.80',
    this.brokenHash,
    this.multiple = false,
  });
  final String evidence;
  final String? brokenHash;
  final bool multiple;

  @override
  Future<IntakeDraft> read(AssistantAttachment file) async {
    final digest = await intakeDigest(file.path);
    final broken = digest == brokenHash;
    return IntakeDraft(
      path: file.path,
      isInvoice: file.isPdf,
      multiple: multiple,
      hash: digest,
      evidence: broken ? '' : evidence,
      originalReadable: !broken,
      error: broken ? '原件已损坏' : null,
    );
  }
}

void main() {
  late Database db;
  late Directory root;
  late AssistantJournal journal;
  late _Model model;
  late HarnessSession session;
  setUp(() async {
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    root = await Directory.systemTemp.createTemp('rt_harness_');
    journal = AssistantJournal(database: db, directory: root);
    session = HarnessSession(model = _Model(), journal, reader: _Reader());
    await session.ready;
  });
  tearDown(() async {
    session.dispose();
    model.dispose();
    await db.close();
    await root.delete(recursive: true);
  });
  test('误粘贴或识别到当前密钥时拒绝整轮，不落聊天、附件、快照或后续请求', () async {
    SharedPreferences.setMockInitialValues({});
    final fx = DeepSeekFixture();
    addTearDown(fx.adapter.dispose);
    const marker = 'synthetic-key-abcd';
    await fx.adapter.connect(marker);
    final chat = HarnessSession(
      fx.adapter,
      journal,
      reader: _Reader(evidence: '${'字' * 13000}$marker'),
    );
    addTearDown(chat.dispose);
    await chat.ready;
    await chat.refresh();
    final source = await File('${root.path}/a.png').writeAsBytes([1]);
    expect(await chat.send('测试 $marker', []), isFalse);
    expect(chat.blockedInput, isTrue);
    expect(chat.issue, contains('API Key'));
    expect(await chat.send('识别', [AssistantAttachment(source.path)]), isFalse);
    expect(chat.blockedInput, isTrue);
    final history = ChatHistory(journal);
    expect(await (await history.attachmentFolder()).list().toList(), isEmpty);
    expect(await history.load(), isEmpty);
    expect((await db.query('assistant_runtime')).single['snapshot'], isNull);
    expect(fx.requests.any((r) => r.url.path.endsWith('completions')), isFalse);
    expect(await chat.send('正常提问', []), isTrue);
    expect(chat.entries.last.kind, 'assistant');
    expect(chat.blockedInput, isFalse);
    await fx.adapter.configure(
      const ModelProviderConfig(
        isDeepSeek: false,
        endpoint: 'https://example.test',
      ),
      key: 'new-synthetic-key',
    );
    await chat.refresh();
    await chat.send('换连接后提问', []);
    final requests = fx.requests.where(
      (r) => r.url.path.endsWith('completions'),
    );
    expect(requests, hasLength(2));
    expect(requests.last.url.host, 'example.test');
    for (final r in requests) {
      expect(utf8.decode(r.bodyBytes), isNot(contains(marker)));
    }
    for (final table in ['assistant_timeline', 'assistant_runtime']) {
      expect(jsonEncode(await db.query(table)), isNot(contains(marker)));
    }
  });

  test('升级后隔离已被密钥拦截的旧轮次和摘要，保留无关聊天', () async {
    const marker = 'retired-credential';
    final history = ChatHistory(journal);
    await history.append('user', '上一条正常消息');
    await history.append('assistant', '收到');
    final bad = await history.append('user', marker);
    await history.append('tool', '读取附件', {
      'result': {'text': marker},
    });
    await history.append('error', '请从内容中移除 API Key 后再发送');
    await history.append('summary', '上下文已自动压缩', {
      'summary': marker,
      'through': bad.id,
    });
    await db.update('assistant_runtime', {'snapshot': marker});
    await db.insert('assistant_episodes', {
      'session': 'old',
      'episode': 'old',
      'part': 0,
      'payload': utf8.encode(marker),
    });
    final restarted = HarnessSession(model, journal);
    addTearDown(restarted.dispose);
    await restarted.ready;
    expect(await db.query('assistant_episodes'), isEmpty);
    expect((await db.query('assistant_runtime')).single['snapshot'], isNull);
    expect(
      jsonEncode(await db.query('assistant_timeline')),
      isNot(contains(marker)),
    );
    await restarted.send('正常提问', []);
    final prompt = jsonEncode(model.prompts.single);
    expect(prompt, contains('上一条正常消息'));
    expect(prompt, isNot(contains(marker)));
    expect(prompt, isNot(contains('已移除可能')));
    await history.load();
    expect((await db.query('assistant_runtime')).single['snapshot'], isNotNull);
  });
  test('仅在工具执行时记录一次脱敏参数，保留模型需要的原始结果', () async {
    final logs = <String>[];
    final history = ChatHistory(journal);
    final tools = HarnessTools(
      history,
      1,
      {},
      () => false,
      (_) {},
      (_) {},
      logSink: (level, module, message, [error, stack]) {
        logs.add('$level $module $message');
      },
    );
    final args = {
      'start_date': '2026-07-01',
      'linked': 'no',
      'offset': 20,
      'name': '未公开店名',
      'number': '物流单号12345',
      'min_cents': 3456,
    };
    final result = await tools.execute('orders_search', args);
    expect(result['count'], 0);
    await tools.execute('read_attachment', {'file_id': '私有附件标识'});
    await tools.execute('show_widget', {'widget': '不可记录的模型原文'});
    final entries = await history.load();
    expect(entries.first.data['args'], args);
    expect(entries.first.data['result'], result);
    expect(logs, hasLength(3));
    expect(logs.first, contains('I LLM 助手调用 orders_search'));
    expect(logs.first, contains('"start_date":"2026-07-01"'));
    expect(logs.first, contains('"offset":20'));
    expect(logs.first, contains('"linked":"no"'));
    expect(logs[1], contains('read_attachment'));
    expect(logs.last, contains('show_widget'));
    for (final secret in [
      '未公开店名',
      '物流单号12345',
      '3456',
      '私有附件标识',
      '不可记录的模型原文',
      'total_cents',
    ]) {
      expect(logs.join(), isNot(contains(secret)));
    }
  });

  test('查账包含截止日的纯日期和带时间记录，排除相邻日期', () async {
    for (final bill in [true, false]) {
      for (final date in [
        '2024-02-28T23:59:59.999',
        '2024-02-29',
        '2024-02-29T00:00:00.000',
        '2024-02-29 23:59:59',
        '2024-03-01',
      ]) {
        await db.insert(bill ? 'invoices' : 'orders', {
          'image_path': 'test.jpg',
          'created_at': date,
          'updated_at': date,
          bill ? 'invoice_date' : 'order_date': date,
          bill ? 'total_amount' : 'amount': 12.34,
        });
      }
      model.tool(
        bill ? 'invoices_search' : 'orders_search',
        (_) => {'start_date': '2024-02-29', 'end_date': '2024-02-29'},
      );
    }
    await session.send('查 2 月 29 日当天的订单和发票', []);
    final results = session.entries
        .where((e) => e.isTool)
        .map((e) => e.data['result']);
    expect(results, hasLength(2));
    for (final result in results) {
      expect(result['count'], 3);
      expect(result['total_cents'], 3702);
    }
  });

  test('查看全部沿用筛选并忽略分页，不再调用模型或改写原查询', () async {
    for (var i = 0; i < 25; i++) {
      await db.insert('orders', {
        'shop_name': i == 0 ? '其他商家' : '小馆 $i',
        'image_path': 'test.jpg',
        'created_at': '2026-07-01',
        'updated_at': '2026-07-01',
        'order_date': '2026-07-01',
        'amount': i.toDouble(),
      });
    }
    model.tool(
      'orders_search',
      (_) => {'name': '小馆', 'offset': 1, 'max_cents': 2300},
    );
    await session.send('查小馆', []);
    final query = session.entries.singleWhere((e) => e.isTool);
    final turns = model.prompts.length, entries = session.entries.length;
    final all = await session.allResults(query);
    final rows = all['records'] as List;
    expect(rows, hasLength(23));
    expect(rows.first['name'], '小馆 23');
    expect(rows.last['name'], '小馆 1');
    expect(all, isNot(contains('next_offset')));
    expect(query.data['result']['records'], hasLength(20));
    expect(query.data['result']['next_offset'], 21);
    expect(session.entries, hasLength(entries));
    expect(model.prompts, hasLength(turns));
  });

  test('重试旧聊天中未核验页数的 PDF 时，须按原件重新核验后才能入账', () async {
    final history = ChatHistory(journal);
    final folder = await history.attachmentFolder();
    const id = '0d0ac769-baca-4f4f-8ec7-653f52f823c0';
    final file = await File('${folder.path}/$id.pdf').writeAsString('pdf');
    await history.append('user', '之前的发票', {
      'files': [
        {
          'file_id': id,
          'name': '历史.pdf',
          'pdf': true,
          'ext': '.pdf',
          'hash': await intakeDigest(file.path),
          'text': '',
          'error': '未能提取文字',
        },
      ],
    });
    final turn = await history.append('user', '补填并录入');
    final tools = HarnessTools(
      history,
      turn.id,
      {},
      () => false,
      (_) {},
      (_) {},
      reader: _Reader(multiple: true),
    );
    final result = await tools.execute('add_invoice', {
      'file_id': id,
      'name': '青禾小馆',
      'amount_cents': 2680,
      'date': '2026-03-01',
    });
    expect(result['error'], contains('拆分'));
    expect(await db.query('invoices'), isEmpty);
  });

  test('模型即使主动补齐字段也不能把多单截图或多票 PDF 当作一份写入', () async {
    final chat = HarnessSession(
      model,
      journal,
      reader: _Reader(multiple: true),
    );
    addTearDown(chat.dispose);
    await chat.ready;
    final files = [
      for (final ext in ['png', 'pdf'])
        AssistantAttachment(
          (await File('${root.path}/many.$ext').writeAsString(ext)).path,
        ),
    ];
    for (final bill in [false, true]) {
      model.tool(
        bill ? 'add_invoice' : 'add_order',
        (_) => {
          'file_id': chat.entries.first.files.elementAt(
            bill ? 1 : 0,
          )['file_id'],
          'name': '青禾小馆',
          'amount_cents': 2680,
          'date': '2026-03-01',
          if (!bill) 'meal': 'lunch',
        },
      );
    }
    await chat.send('入账', files);
    final tools = chat.entries.where((e) => e.isTool);
    expect(tools, hasLength(2));
    for (final call in tools) {
      expect(call.hasLedgerChange, isFalse);
      expect(call.data['result']['error'], contains('拆分'));
    }
    expect(await db.query('orders'), isEmpty);
    expect(await db.query('invoices'), isEmpty);
  });
  test('普通自然语言和原图走同一次工具循环，逐步展示，隔轮可改账和回滚', () async {
    final f = await File(
      '${root.path}/test.png',
    ).writeAsBytes([137, 80, 78, 71, 3, 4]);
    model.tool('orders_search', (_) => {'name': '青禾小馆'});
    model.tool('add_order', (s) {
      final content = (jsonDecode(s) as List)[1]['content'];
      final text = content is String
          ? content
          : content.first['text'] as String;
      final id = jsonDecode(text.substring(text.indexOf('{')))['file_id'];
      return {
        'file_id': id,
        'name': '青禾小馆',
        'amount_cents': 2680,
        'meal': 'lunch',
        'date': '2026-03-01',
        'delivery_cents': 200,
      };
    });
    model.tool('orders_search', (_) => {'name': '青禾小馆'});
    await session.send('帮我整理一下', [AssistantAttachment(f.path)]);
    expect(session.issue, isNull);
    expect(session.entries.map((e) => e.kind), [
      'user',
      'tool',
      'tool',
      'tool',
      'assistant',
    ], reason: session.entries.map((e) => e.body).join(' '));
    expect(jsonEncode(model.prompts.first), contains('data:image/png;base64'));
    expect(
      jsonEncode(model.prompts.skip(1).toList()),
      isNot(contains('base64,')),
    );
    expect(
      (await db.query('assistant_runtime')).single['snapshot'] as String,
      isNot(contains('base64,')),
    );
    expect(jsonEncode(model.prompts.last), contains('delivery_cents'));
    expect(
      (session.entries[3].data['result']['records'] as List)
          .single['delivery_cents'],
      200,
    );
    expect((await db.query('orders')).single['amount'], 26.80);
    model.tool(
      'edit_record',
      (_) => {'kind': 'order', 'id': 1, 'amount_cents': 2760},
    );
    await session.send('刚才的金额改为 27.60', []);
    expect((await db.query('orders')).single['amount'], 27.60);
    expect(jsonEncode(model.prompts.last), contains('青禾小馆'));
    final edit = session.entries.lastWhere((e) => e.hasLedgerChange);
    await session.rewind(edit, session.entries.last.id);
    session.dispose();
    session = HarnessSession(model, journal, reader: _Reader());
    await session.ready;
    expect(session.entries.last.body, '刚才的金额改为 27.60');
    model.tool('orders_search', (_) => {'id': 1});
    await session.send('刚才订单的实付是多少？', []);
    final nextPrompt = jsonEncode(model.prompts.last);
    expect(nextPrompt, isNot(contains('刚才的金额改为 27.60')));
    expect(nextPrompt, contains('已回滚'));
    expect((await db.query('orders')).single['amount'], 26.80);
    await session.rewind(session.entries[2], session.entries.last.id);
    expect(await db.query('orders'), isEmpty);
    expect(session.entries.map((e) => e.kind), ['user', 'tool']);
    await session.send('上一轮有附件吗？', []);
    final context = jsonEncode(model.prompts.last);
    expect(context, contains('test.png'));
    expect(context, isNot(contains('帮我整理一下')));
  });
  test('混合选择中原件已失效时指出文件名，整条消息留在草稿且清理临时副本', () async {
    final valid = await File(
      '${root.path}/photo.png',
    ).writeAsBytes([137, 80, 78, 71, 1]);
    final sent = await session.send('整理', [
      AssistantAttachment(valid.path),
      AssistantAttachment('${root.path}/lost.pdf'),
    ]);
    expect(sent, isFalse);
    expect(session.issue, contains('lost.pdf'));
    expect(session.entries, isEmpty);
    expect(model.prompts, isEmpty);
    expect((await ChatHistory(journal).attachmentFolder()).listSync(), isEmpty);
    expect(valid.existsSync(), isTrue);
  });

  test('回滚仅移除被截断消息的私有附件，还原后清理旧账本副本，保留相册原件', () async {
    final f = await File(
      '${root.path}/input.png',
    ).writeAsBytes([137, 80, 78, 71, 1]);
    model.tool('add_order', (s) {
      final content = (jsonDecode(s) as List)[1]['content'] as List;
      final text = content.first['text'] as String;
      return {
        'file_id': jsonDecode(text.substring(text.indexOf('{')))['file_id'],
        'name': '青禾小馆',
        'amount_cents': 2680,
        'meal': 'lunch',
        'date': '2026-03-01',
      };
    });
    await session.send('保存订单', [AssistantAttachment(f.path)]);
    final point = session.entries.singleWhere((e) => e.hasLedgerChange);
    final dir = await ChatHistory(journal).attachmentFolder();
    final first = (await dir.list().single).path;
    await session.send('再看看', [AssistantAttachment(f.path)]);
    expect(await dir.list().length, 2);
    await session.rewind(point, session.entries.last.id);
    expect((await dir.list().single).path, first);
    await AssistantSchema.reset(db);
    expect(await ChatHistory(journal).load(), isEmpty);
    expect(await File(first).exists(), isFalse);
    expect(await f.exists(), isTrue);
  });

  test('压缩后的旧附件不随分页丢失，按 ID 读取仍遵守手动清除边界', () async {
    final photo = await File(
      '${root.path}/receipt.png',
    ).writeAsBytes([137, 80, 78, 71, 4]);
    await session.send('请保留这张图', [AssistantAttachment(photo.path)]);
    final file = session.entries.first.files.single;
    final folder = await ChatHistory(journal).attachmentFolder();
    final path = (await folder.list().single).path;
    final chat = ChatHistory(journal);
    final through = session.entries.last.id;
    await chat.append('summary', '上下文已自动压缩', {
      'through': through,
      'summary': '上次有附件',
    });
    for (var i = 0; i < ChatHistory.pageSize; i++) {
      await chat.append('assistant', '新回复');
    }
    session.dispose();
    session = HarnessSession(model, journal);
    await session.ready;
    expect(await File(path).exists(), isTrue);
    expect(session.entries, hasLength(ChatHistory.pageSize));
    expect(session.entries.any((e) => e.kind == 'summary'), isFalse);
    model.tool('read_attachment', (_) => {'file_id': file['file_id']});
    final turn = model.prompts.length;
    await session.send('再读一下', []);
    expect(jsonEncode(model.prompts[turn]), contains('上次有附件'));
    expect(jsonEncode(model.prompts[turn]), isNot(contains('请保留这张图')));
    final tool = session.entries.singleWhere((e) => e.isTool);
    expect(tool.data['result']['name'], photo.uri.pathSegments.last);
    await session.clearContext();
    expect(await chat.attachment(file['file_id'] as String), isNull);
    expect(await File(path).exists(), isTrue);
  });

  test('上下文压缩与清除分别保留可追溯分隔符，跨重启不带入清除前消息', () async {
    for (int i = 0; i < 16; i++) {
      await session.send('历史文字$i', []);
    }
    session.dispose();
    session = HarnessSession(model, journal);
    await session.ready;
    expect(session.entries, hasLength(ChatHistory.pageSize));
    await session.send('第十七轮', []);
    expect(model.summaries, 1);
    expect(jsonEncode(model.prompts.last), contains('曾经处理过一张发票'));
    expect(jsonEncode(model.prompts.last), isNot(contains('历史文字0')));
    await Future.wait([session.clearContext(), session.clearContext()]);
    expect(session.canClearContext, isFalse);
    session.dispose();
    session = HarnessSession(model, journal);
    await session.ready;
    expect(session.canClearContext, isFalse);
    await session.clearContext();
    expect(session.entries.where((e) => e.boundary), hasLength(2));
    await session.send('新的问题', []);
    expect(session.canClearContext, isTrue);
    expect(jsonEncode(model.prompts.last), isNot(contains('历史文字')));
    expect(jsonEncode(model.prompts.last), isNot(contains('曾经处理过')));
  });
  test('工具出错会在消息流显示并反馈给模型，合法 ChatKit 卡片可继续展示', () async {
    model.tool(
      'link_orders',
      (_) => {
        'invoice_id': 9,
        'order_ids': [1, 2],
      },
    );
    model.tool(
      'show_widget',
      (_) => {
        'widget': jsonEncode({
          'type': 'Card',
          'children': [
            {'type': 'Title', 'value': '尚缺发票'},
          ],
        }),
      },
    );
    await session.send('关联订单', []);
    expect(session.entries[1].data['result']['error'], contains('发票不存在'));
    expect(session.entries[2].data['result']['displayed'], true);
    expect(session.entries.where((e) => e.hasLedgerChange), isEmpty);
    expect(session.entries.last.body, '完成');
    expect(
      validChatWidget({
        'type': 'Card',
        'children': [
          {'type': 'Script'},
        ],
      }),
      false,
    );
  });

  test('按分统计跨页明细，区分实付、票面与未关联，详情在一次查询返回双向单据', () async {
    const day = '2026-02-28';
    const file = '/local/data/private.pdf';
    final invoice = await db.insert('invoices', {
      'seller_name': '禾田餐饮公司',
      'total_amount': 0.02,
      'invoice_date': day,
      'image_path': file,
      'created_at': day,
      'updated_at': day,
    });
    for (var i = 1; i <= 25; i++) {
      final order = await db.insert('orders', {
        'shop_name': i <= 2 ? '小馆' : '小馆 $i',
        'amount': i / 100,
        'order_date': '${day}T22:00:00',
        'meal_time': i <= 2 ? 'lunch' : 'dinner',
        'image_path': '/private/pic.png',
        'created_at': day,
        'updated_at': day,
      });
      if (i <= 2) {
        await db.insert('invoice_order_relations', {
          'invoice_id': invoice,
          'order_id': order,
        });
      }
    }
    for (final group in ['name', 'month', 'meal', 'linked', 'day', null]) {
      model.tool(
        'ledger_statistics',
        (_) => {
          'kind': 'order',
          'start_date': day,
          'end_date': day,
          'group_by': ?group,
          if (group == null) 'linked': 'no',
        },
      );
    }
    model.tool(
      'ledger_statistics',
      (_) => {'kind': 'invoice', 'group_by': 'name'},
    );
    model.tool('orders_search', (_) => {'meal': 'lunch'});
    model.tool('get_record', (_) => {'kind': 'invoice', 'id': invoice});
    model.tool('get_record', (_) => {'kind': 'order', 'id': 1});
    model.tool('get_record', (_) => {'kind': 'order', 'id': 999});
    await session.send('只核对当日统计与合开发票', []);
    final tools = session.entries.where((e) => e.isTool).toList();
    expect(
      tools,
      hasLength(11),
      reason: session.entries.map((e) => e.body).join(' '),
    );
    expect(tools.any((e) => e.hasLedgerChange), isFalse);
    final data = tools.map((e) => e.data['result']).toList();
    for (final item in data.take(5)) {
      expect(item['count'], 25, reason: '$item');
      expect(item['total_cents'], 325);
    }
    expect(data.first['group_count'], 24);
    expect(data.first['records'], hasLength(20));
    expect(data.first['next_offset'], 20);
    final turns = model.prompts.length;
    final all = await session.allResults(tools.first);
    expect(all['records'], hasLength(24));
    expect(model.prompts, hasLength(turns));
    expect(data[1]['records'].single['label'], '2026-02');
    expect(data[2]['records'].last['label'], 'lunch');
    expect(data[3]['records'].last['total_cents'], 3);
    expect(data[4]['records'].single['label'], day);
    expect(data[5]['total_cents'], 322);
    expect(data[6]['total_cents'], 2);
    expect(data[7]['count'], 2);
    expect(data[8]['records'], hasLength(3));
    expect(data[8]['records'].first['original'], 'pdf');
    expect(data[8]['records'].last['kind'], 'order');
    expect(data[9]['records'].last['name'], '禾田餐饮公司');
    expect(data[10]['records'], isEmpty);
    expect(jsonEncode(data), isNot(contains('/private')));
    expect(await db.query('invoice_order_relations'), hasLength(2));
  });

  test('仅在有效上下文内将助手单据关联回原附件，清除后仍能查账', () async {
    final f = await File(
      '${root.path}/detail.png',
    ).writeAsBytes([137, 80, 78, 71, 2, 3]);
    model.tool('add_order', (s) {
      final text = jsonDecode(s)[1]['content'].first['text'] as String;
      return {
        'file_id': jsonDecode(text.substring(text.indexOf('{')))['file_id'],
        'name': '测试商家',
        'amount_cents': 1920,
        'meal': 'dinner',
        'date': '2026-04-01',
      };
    });
    await session.send('录入', [AssistantAttachment(f.path)]);
    final ref = session.entries.first.files.single['file_id'];
    for (final clear in [false, true]) {
      if (clear) await session.clearContext();
      model.tool('get_record', (_) => {'kind': 'order', 'id': 1});
      await session.send('订单详情', []);
      final result = session.entries.lastWhere((e) => e.isTool).data['result'];
      expect(result['records'].first['name'], '测试商家');
      expect(result['records'].first['file_id'], clear ? isNull : ref);
    }
  });

  test('只查重分别报告同一文件、同号金额冲突和疑似项，不泄漏路径或生成写账回执', () async {
    final f = await File(
      '${root.path}/one.png',
    ).writeAsBytes([137, 80, 78, 71, 5, 6]);
    await db.insert('orders', {
      'image_path': f.path,
      'order_number': 'AB 12',
      'shop_name': '西街面馆',
      'amount': 19.8,
      'meal_time': 'lunch',
      'created_at': '2026-07-22',
      'updated_at': '2026-07-22',
      'order_date': '2026-07-22T13:00:00',
    });
    model.tool('find_duplicates', (_) => {});
    model.tool(
      'find_duplicates',
      (_) => {'kind': 'order', 'number': 'ab12', 'amount_cents': 2000},
    );
    model.tool(
      'find_duplicates',
      (_) => {
        'kind': 'order',
        'name': '西街面馆',
        'date': '2026-07-22',
        'amount_cents': 1980,
      },
    );
    model.tool('find_duplicates', (_) => {'kind': 'invoice', 'number': 'AB12'});
    model.tool('list_attachments', (_) => {});
    await session.send('只查重，不入库', [AssistantAttachment(f.path)]);
    final results = session.entries
        .where((e) => e.isTool)
        .map((e) => e.data['result'])
        .toList();
    expect(
      results,
      hasLength(5),
      reason: session.entries.map((e) => e.body).join(' '),
    );
    expect(results.first['records'].single['reason'], '附件内容相同');
    expect(results[1]['records'].single['reason'], '同号但金额不同');
    expect(results[2]['records'].single['rule'], 'suspectedFields');
    expect(results[3]['records'], isEmpty);
    final index = results.last['records'].single;
    expect(index['current'], isTrue);
    expect(index['status'], 'duplicate');
    expect(index['issue'], '附件内容相同');
    expect(index['file_id'], session.entries.first.files.single['file_id']);
    expect(jsonEncode(results), isNot(contains('hash')));
    expect(jsonEncode(results), isNot(contains('image_path')));
    expect(
      jsonEncode(model.prompts),
      isNot(contains(jsonEncode(root.path).replaceAll('"', ''))),
    );
    expect(await db.query('orders'), hasLength(1));
    expect(await db.query('invoices'), isEmpty);
    expect(session.entries.any((e) => e.hasLedgerChange), isFalse);
  });

  test('大批重复附件按页落库，按日期查找和重启后仍可查看原始匹配', () async {
    final files = <AssistantAttachment>[];
    const n = 150;
    const pairs = n * (n - 1) ~/ 2;
    for (var i = 0; i < n; i++) {
      final file = await File('${root.path}/重复票据-$i.pdf').writeAsBytes([42]);
      files.add(AssistantAttachment(file.path));
    }
    model.tool('find_duplicates', (_) => {'offset': pairs - 3});
    model.tool('list_attachments', (_) => {'offset': n - 2});
    await session.send('核对重复', files);
    final queries = session.entries.where((e) => e.isTool).toList();
    expect(queries, hasLength(2));
    final duplicate = queries.first;
    expect(duplicate.data['result']['count'], pairs);
    expect(duplicate.data['result']['records'], hasLength(3));
    final calls = model.prompts.last
        .where((m) => m['role'] == 'tool')
        .map((m) => jsonDecode(m['content'] as String))
        .toList();
    expect(calls.first['records'], hasLength(3));
    expect(calls.first['records'].last['source'], '重复票据-149.pdf');
    expect(calls.last['records'], hasLength(2));
    expect(calls.last['records'].last['status'], 'duplicate');
    for (final table in ['assistant_timeline', 'assistant_query_pages']) {
      final size = (await db.rawQuery(
        "SELECT MAX(length(CAST(data AS BLOB))) AS bytes FROM $table",
      )).single['bytes'];
      expect(size, lessThan(256 * 1024));
    }
    final restored = HarnessSession(model, journal);
    addTearDown(restored.dispose);
    await restored.ready;
    await restored.showDay(duplicate.time);
    final old = restored.visible.entries.firstWhere(
      (e) => e.id == duplicate.id,
    );
    final requests = model.prompts.length;
    final all = await restored.allResults(old);
    expect(all['records'], hasLength(pairs));
    expect(all['records'].first['source'], '重复票据-1.pdf');
    expect(all['records'].last['source'], '重复票据-149.pdf');
    expect(model.prompts, hasLength(requests));
    await restored.clearContext();
    expect((await restored.allResults(old))['records'], hasLength(pairs));
    final history = ChatHistory(journal);
    expect(await history.attachmentIndex(all: true, turn: 0), isEmpty);
    await AssistantSchema.reset(db);
    expect(await db.query('assistant_query_pages'), isEmpty);
  });

  test('旧聊天超大查重行按字节分段迁移，不截断中文或重复生成页面', () async {
    final rows = List.generate(
      3200,
      (i) => {
        'source': '中文票据-$i.pdf',
        'reason': '名称、日期与金额相同，疑似重复',
        'file_id': 'file-$i',
      },
    );
    final data = jsonEncode({
      'tool': 'find_duplicates',
      'args': {'offset': 100},
      'result': {'count': rows.length, 'records': rows},
    });
    expect(utf8.encode(data).length, greaterThan(256 * 1024));
    await db.insert('assistant_timeline', {
      'kind': 'tool',
      'body': '检查重复',
      'at_ms': 12345,
      'data': data,
    });
    final history = ChatHistory(journal);
    for (var attempt = 0; attempt < 2; attempt++) {
      final entry = (await history.load()).single;
      expect(entry.data['result']['records'], hasLength(20));
      expect(entry.data['result']['next_offset'], 120);
      expect((await history.querySnapshot(entry))['records'], rows);
    }
    await db.delete('assistant_timeline');
    expect(await db.query('assistant_query_pages'), isEmpty);
  });

  test('附件快照跨页可查，模型只接收本页，清除不会重新暴露旧文件', () async {
    final files = <AssistantAttachment>[];
    for (var i = 0; i < 23; i++) {
      final file = await File('${root.path}/$i.pdf').writeAsBytes([i + 1]);
      files.add(AssistantAttachment(file.path));
    }
    model.tool('list_attachments', (_) => {});
    model.tool('list_attachments', (_) => {'offset': 20});
    await session.send('本轮有几份附件', files);
    final rows = session.entries.where((e) => e.isTool).toList();
    expect(rows, hasLength(2));
    final first = rows.first.data['result'];
    expect(first['records'], hasLength(23));
    final calls = model.prompts.last
        .where((m) => m['role'] == 'tool')
        .map((m) => jsonDecode(m['content'] as String))
        .toList();
    expect(calls.first['records'], hasLength(20));
    expect(calls.first['next_offset'], 20);
    expect(calls.last['records'], hasLength(3));
    expect(calls.last['records'].first['name'], '20.pdf');
    model.tool('list_attachments', (_) => {'scope': 'available'});
    await session.send('上一条消息中的附件', []);
    expect(
      session.entries
          .lastWhere((e) => e.isTool)
          .data['result']['records']
          .first['current'],
      isFalse,
    );
    await session.clearContext();
    model.tool('list_attachments', (_) => {'scope': 'available'});
    await session.send('现在能访问几份', []);
    expect(
      session.entries.lastWhere((e) => e.isTool).data['result']['records'],
      isEmpty,
    );
    expect(first['records'], hasLength(23));
  });

  test('混合批次按需补图，计数和额度每次请求独立，后续聊天与快照均不带图片字节', () async {
    final files = <AssistantAttachment>[];
    for (var i = 0; i < 47; i++) {
      final ext = i < 35 ? 'png' : 'pdf';
      final file = await File(
        '${root.path}/$i.$ext',
      ).writeAsBytes([137, 80, 78, 71, i]);
      files.add(AssistantAttachment(file.path));
    }
    String key(int i) => session.entries.first.files.elementAt(i)['file_id'];
    model.tool('find_duplicates', (_) => {});
    model.tool('read_attachment', (_) => {'file_id': key(27), 'image': true});
    model.tool('read_attachment', (_) => {'file_id': key(44)});
    model.tool('list_attachments', (_) => {});
    expect(await session.send('只查重，不录入', files), isTrue);
    expect(session.entries.last.kind, 'assistant');
    List<String> urls(int i) => [
      for (final message in model.prompts[i])
        if (message['content'] case List parts)
          for (final part in parts)
            if (part['type'] == 'image_url') part['image_url']['url'] as String,
    ];
    expect(urls(0), hasLength(4));
    expect(urls(1), isEmpty);
    expect(urls(2), [
      'data:image/png;base64,${base64Encode([137, 80, 78, 71, 27])}',
    ]);
    expect(jsonEncode(model.prompts[2]), contains('file_id=${key(27)}'));
    expect(urls(3), isEmpty);
    expect(urls(4), isEmpty);
    expect(session.entries[1].data['result']['checked'], 47);
    expect(session.entries[2].data['result']['image_attached'], isTrue);
    expect(session.entries[4].data['result']['count'], 47);
    expect(session.entries.any((e) => e.hasLedgerChange), isFalse);
    expect(
      jsonEncode(await db.query('assistant_runtime')),
      isNot(contains('base64,')),
    );
    expect(
      jsonEncode(await db.query('assistant_timeline')),
      isNot(contains('base64,')),
    );

    await session.send('刚才有几张图？', []);
    expect(urls(5), isEmpty);
    final old = key(27);
    final copy = File(
      '${(await ChatHistory(journal).attachmentFolder()).path}/$old.png',
    );
    await copy.writeAsBytes([137, 80, 78, 71, 90]);
    model.tool('read_attachment', (_) => {'file_id': old, 'image': true});
    await session.send('再核对图片', []);
    expect(
      session.entries.lastWhere((e) => e.isTool).data['result']['error'],
      contains('已变化'),
    );
    expect(urls(7), isEmpty);
  });

  test('有损坏原件时逐份处理，可读单据保留回执和回滚，全部不可读保留草稿', () async {
    final good = await File(
      '${root.path}/实付.png',
    ).writeAsBytes([137, 80, 78, 71, 4]);
    final bad = await File('${root.path}/损坏.pdf').writeAsBytes([0, 1, 2]);
    session.dispose();
    session = HarnessSession(
      model,
      journal,
      reader: _Reader(brokenHash: await intakeDigest(bad.path)),
    );
    await session.ready;
    final stored = <AssistantAttachment>[];
    expect(
      await session.send('录入', [
        AssistantAttachment(bad.path),
      ], onAttachmentsStored: stored.addAll),
      isFalse,
    );
    expect(stored, isEmpty);
    expect(session.entries, isEmpty);
    expect(model.prompts, isEmpty);
    expect(session.issue, contains('损坏.pdf'));
    model.tool('find_duplicates', (_) => {});
    model.tool(
      'add_order',
      (_) => {
        'file_id': session.entries.first.files.first['file_id'],
        'name': '小店',
        'amount_cents': 1000,
        'meal': 'lunch',
        'date': '2026-02-03',
      },
    );
    model.tool(
      'add_invoice',
      (_) => {
        'file_id': session.entries.first.files.last['file_id'],
        'name': '销售方',
        'amount_cents': 1000,
        'date': '2026-02-03',
      },
    );
    model.tool('list_attachments', (_) => {});
    await session.send(
      '录入',
      [AssistantAttachment(good.path), AssistantAttachment(bad.path)],
      onAttachmentsStored: (files) {
        expect(session.entries.single.kind, 'user');
        expect(model.prompts, isEmpty);
        stored.addAll(files);
      },
    );
    expect(stored.single.path, good.path);
    expect(session.entries.last.kind, 'assistant');
    expect(session.entries.first.files.last['unreadable'], true);
    expect(session.entries[1].data['result']['failed'], ['损坏.pdf']);
    expect(session.entries[3].data['result']['error'], contains('原件'));
    expect(session.entries[4].data['result']['counts'], {
      'recorded': 1,
      'unreadable': 1,
    });
    expect(await db.query('orders'), hasLength(1));
    expect(await db.query('invoices'), isEmpty);
    final point = session.entries.singleWhere((e) => e.hasLedgerChange);
    await session.rewind(point, session.entries.last.id);
    expect(await db.query('orders'), isEmpty);
    expect(session.entries.first.files, hasLength(2));
  });

  test('长 PDF 只保留有界预览，按需从校验后的原件读到末尾，支持再次启动', () async {
    final evidence = '正文' * 7000 + '合计 18.00';
    final pdf = await File('${root.path}/凭据.pdf').writeAsString('PDF 测试');
    final reader = _Reader(evidence: evidence);
    session.dispose();
    session = HarnessSession(model, journal, reader: reader);
    await session.ready;
    await session.send('预览', [AssistantAttachment(pdf.path)]);
    final info = session.entries.first.files.single;
    expect(info['text_truncated'], true);
    expect(info['text'].length, lessThan(evidence.length));
    expect(jsonEncode(model.prompts.first), isNot(contains('合计 18.00')));
    session.dispose();
    session = HarnessSession(model, journal, reader: reader);
    await session.ready;
    for (final offset in [0, 6000, 12000]) {
      model.tool(
        'read_attachment',
        (_) => {'file_id': info['file_id'], 'offset': offset},
      );
    }
    await session.send('核对全部文字', []);
    final parts = session.entries
        .where((e) => e.isTool)
        .map((e) => e.data['result']);
    expect(parts.map((p) => p['next_offset']), [6000, 12000, null]);
    expect(parts.map((p) => p['text']).join(), evidence);
    expect(jsonEncode(model.prompts.last), contains('合计 18.00'));
  });
}
