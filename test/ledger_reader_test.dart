import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';

import 'support/ledger_performance_fixture.dart';

void main() {
  late LedgerPerformanceFixture ledger;
  late LedgerReader reader;
  late DateTime now;

  setUp(() async {
    ledger = await LedgerPerformanceFixture.open();
    addTearDown(ledger.close);
    now = DateTime(2026, 12, 12);
    reader = LedgerReader(database: ledger.database, clock: () => now);
  });

  Future<int> order(
    String shop,
    double amount, {
    String? date = '2026-12-01',
    String number = 'SECRET-O',
  }) => ledger.orders.insert(
    Order(
      imagePath: '/private/SECRET.webp',
      orderNumber: number,
      orderDate: date,
      shopName: shop,
      amount: amount,
      createdAt: '2026-12-11T13:00:00',
    ),
  );
  Future<int> invoice(
    String seller, {
    String number = 'SECRET-I',
    String date = '2026-12-10',
  }) => ledger.invoices.insert(
    Invoice(
      imagePath: '/private/SECRET.pdf',
      invoiceNumber: number,
      invoiceDate: date,
      sellerName: seller,
      totalAmount: 55,
      createdAt: '2026-12-11T10:00:00',
    ),
  );
  Future<LedgerAnswer> ask(String text) async => (await reader.ask(text))!;
  test('识别待发送指令不会更改上一页的引用和选中范围', () async {
    await order('保存', 22);
    await ask('本月未关联订单');
    for (final text in ['第一张关联订单', '「保存」的订单', '待关联订单', '只看第一家']) {
      expect(LedgerReader.recognizes(text), isTrue, reason: text);
    }
    expect(LedgerReader.recognizes('关联订单'), isFalse);
    expect(LedgerReader.recognizes('只看'), isFalse);
    expect((await ask('只看第一家')).text, contains('保存'));
    expect((await ask('只看本月未关联订单')).text, contains('保存'));
    final all = (await ask('未关联订单')).text;
    for (final text in ['先看看还有几笔待关联订单', '还有多少未关联订单']) {
      expect((await ask(text)).text, all, reason: text);
    }
  });

  Future<Map<String, dynamic>> call(
    String tool, [
    Map<String, dynamic> args = const {},
  ]) async =>
      await reader.tools.singleWhere((t) => t.name == tool).executable!(args)
          as Map<String, dynamic>;
  Future<int> changes() async =>
      (await ledger.database.rawQuery(
            'SELECT total_changes() AS n',
          )).single['n']
          as int;

  test('本机问金额按实付与票面分别汇总，不把混合请求或写入指令当成查询', () async {
    await order('餐厅', 23.50);
    await order('餐厅', 34.50);
    await order('上月餐厅', 99, date: '2026-11-10');
    await invoice('餐饮公司');
    for (final question in [
      '这个月实付多少？',
      '本月花了多少钱',
      '本月订单实付金额是多少',
      '本月有几笔订单',
      '本月的订单一共多少钱',
    ]) {
      final answer = (await ask(question)).listing!;
      expect(answer.cents, 5800, reason: question);
      expect(answer.invoice, isFalse);
    }
    for (final question in [
      '这个月开票金额是多少？',
      '本月发票合计多少',
      '本月有多少张发票',
      '这个月开了多少钱的发票',
    ]) {
      final answer = (await ask(question)).listing!;
      expect(answer.cents, 5500, reason: question);
      expect(answer.invoice, isTrue);
    }
    expect((await ask('上个月的实付总额')).listing!.cents, 9900);
    for (final question in [
      '取消这个月订单',
      '这个月开票金额和实付差多少',
      '本月发票实付多少',
      '订单实付修改为30',
      '帮我保存本月发票',
    ]) {
      expect(await reader.ask(question), isNull, reason: question);
    }
  });

  test('按店和翻页绑定本次查询，跨月份、穿插其他问题也指向原单', () async {
    const name = '下一页 · 第1家 ¥12.00';
    final first = await order(name, 12.0);
    for (var i = 0; i < 5; i++) {
      await order(name, 23.0);
    }
    await order('第二家', 10);
    await invoice('票据销售方');
    final grouped = (await ask('本月未关联订单')).listing!;
    expect(grouped.shopCount, 2);
    final target = grouped.lines.first;
    expect(target.name, name);
    expect(target.cents, 12700);
    expect(target.link, isNull);
    final ticket = (await ask('本月发票')).listing!;
    expect(await ticket.lines.single.link!.route(), startsWith('/invoices/'));
    now = DateTime(2027, 1);
    final details = (await reader.follow(target.shop!)).listing!;
    expect(details.number, 1);
    expect(details.pages, 2);
    expect(details.lines, hasLength(5));
    expect(details.previous, isNull);
    await ask('今年的订单');
    final second = (await reader.follow(details.next!)).listing!;
    expect(second.number, 2);
    expect(second.count, 6);
    expect(second.next, isNull);
    expect(await second.lines.single.link!.route(), '/orders/$first');
    expect((await reader.follow(second.previous!)).listing!.number, 1);
    expect((await ask('下一页')).listing!.number, 2);
    expect((await ask('上一页')).listing!.number, 1);
    expect((await ask('上一页')).listing, isNull);
  });

  test('已变化的账本、还原与其他会话不能用旧查询继续翻页', () async {
    for (var i = 0; i < 6; i++) {
      await order('店铺', i + 1.0);
    }
    final step = (await ask('订单')).listing!.next!;
    final other = LedgerReader(database: ledger.database);
    expect((await other.follow(step)).links, isEmpty);
    LedgerCoordinator.didChange();
    expect((await reader.follow(step)).text, contains('重新查询'));
    final shop = (await ask('本月未开票订单')).listing!.lines.single.shop!;
    reader.clear();
    expect((await reader.follow(shop)).links, isEmpty);
    final step2 = (await ask('订单')).listing!.next!;
    LedgerCoordinator.didRestore();
    expect((await reader.follow(step2)).links, isEmpty);
  });

  test('按全量命中汇总，商家与订单重排后仍打开原来那笔，明确刷新才重查', () async {
    final target = await order('稻香餐厅', 26.8);
    await order(' 稻香餐厅 ', 33.2, date: '2026-12-02');
    await order('隔壁店', 55);
    await order('跨月', 1000, date: '2026-11-30');
    final summary = await ask('本月未关联的有哪些？');
    expect(summary.text, contains('3 笔，合计 ¥115.00'));
    expect(summary.text, contains('1. 稻香餐厅 · 2 笔 · ¥60.00'));
    expect(summary.links, isEmpty);
    await order('新店', 300, date: '2026-12-12');
    final first = await ask('只看第一家');
    expect(first.text, contains('2 笔，合计 ¥60.00'));
    expect(first.links, hasLength(2));
    await order('稻香餐厅', 45, date: '2026-12-12');
    final link = (await ask('打开第二笔')).links.single;
    expect(await link.route(), '/orders/$target');
    expect((await ask('现在还有几笔？')).text, contains('3 笔，合计 ¥105.00'));
    expect(await link.route(), '/orders/$target');
    final row = (await ledger.orders.getById(target))!;
    await ledger.orders.update(row.copyWith(imagePath: '/changed.webp'));
    expect(await link.route(), isNull);
    expect((await ask('打开第三笔')).links, isEmpty);
  });

  test('查号精确命中，日期缺失回退到创建日，查双向关系且关联改变时原入口失效', () async {
    final id = await order('早餐店', 12, date: null, number: '001');
    await order('其他店', 30, number: '0011');
    final ticket = await invoice('销售方甲', number: 'INV-001');
    await ledger.relations.replaceRelationsForInvoice(ticket, [id]);
    expect((await ask('昨天的订单')).links, hasLength(1));
    final link = (await ask('查订单号：001')).links.single;
    expect(await link.route(), '/orders/$id');
    final related = (await ask('第一笔关联的发票')).links.single;
    expect(await related.route(), '/invoices/$ticket');
    expect(await (await ask('第一张关联了哪些订单')).links.single.route(), '/orders/$id');
    expect(
      await (await ask('发票号码 INV-001')).links.single.route(),
      '/invoices/$ticket',
    );
    expect(await (await ask('查「早餐店」的订单')).links.single.route(), '/orders/$id');
    await ledger.relations.replaceRelationsForInvoice(ticket, []);
    expect(await link.route(), isNull);
    expect(await related.route(), isNull);
    expect((await ask('第一笔的关联')).links, isEmpty);
    expect(await reader.ask('删除本月全部未关联订单'), isNull);
    expect(await reader.ask('给商家发一条催票消息'), isNull);
  });

  test('销售历史按发票计，保留分店差异，混合门店不贡献票数', () async {
    final same = await invoice('Ａ餐饮公司', date: '2026-12-11');
    final mixed = await invoice('A餐饮公司');
    final other = await invoice('A餐饮公司');
    await ledger.relations.replaceRelationsForInvoice(same, [
      await order('甲店', 26.8),
      await order('甲店', 33.2),
    ]);
    await ledger.relations.replaceRelationsForInvoice(mixed, [
      await order('甲店', 12),
      await order('甲店北区', 13),
    ]);
    await ledger.relations.replaceRelationsForInvoice(other, [
      await order('甲店北区', 20),
    ]);
    await ask('本月发票');
    final history = await ask('第一张的销售方历史');
    expect(history.text, contains('3 张已关联发票'));
    expect(history.text, contains('甲店 · 1 张'));
    expect(history.text, contains('甲店北区 · 1 张'));
    expect(history.text, contains('1 张涉及多店'));
    final result = await call('invoices_search', {'period': 'month'});
    final args = {'ref': result['records'][0]['ref']};
    expect(await call('seller_history_get', args), {
      'invoice_count': 3,
      'mixed_or_unknown': 1,
      'shop_count': 2,
      'top_counts': [1, 1],
    });
    final related = await call('relations_get', args);
    expect(related['count'], 2);
    expect(related['total_cents'], 6000);
    expect(
      jsonEncode([result, related]),
      isNot(matches(r'甲店|餐饮公司|SECRET|/private')),
    );
  });

  test('工具按分合计全部命中，翻页使用原快照，跨工具与跨轮引用不通用', () async {
    final expected = await ledger.orders.search();
    final total = expected.fold<int>(
      0,
      (sum, row) => sum + (row.amount * 100).round(),
    );
    final first = await call('orders_search');
    expect(first['count'], LedgerPerformanceFixture.orderCount);
    expect(first['total_cents'], total);
    expect(first['records'], hasLength(5));
    final page = {'page_ref': first['next_page_ref']};
    expect(await call('invoices_search', page), contains('error'));
    await order('新店', 10);
    final second = await call('orders_search', page);
    expect(second['count'], expected.length);
    expect(second['total_cents'], total);
    expect(await reader.links[5].route(), '/orders/${expected[5].id}');
    final link = reader.links[5];
    final staleTool = reader.tools.first;
    reader.beginTurn();
    expect(reader.links, isEmpty);
    expect(await staleTool.executable!(<String, dynamic>{}), contains('error'));
    expect(await call('orders_search', page), contains('error'));
    expect(await (await ask('打开第一笔')).links.single.route(), await link.route());
    reader.clear();
    expect(await link.route(), isNull);
    expect((await ask('打开第一笔')).links, isEmpty);
  });

  test('工具成功后才发布本机卡片。多次查询逐页绑定正确的订单和发票，工具包内不传店名', () async {
    for (var i = 0; i < 7; i++) {
      await order('原始店名$i', 40 + i.toDouble(), number: 'age$i');
    }
    final id = await invoice('私密公司');
    await ask('本月发票');
    reader.beginTurn(stageResults: true);
    await call('orders_search');
    // An abandoned model request must not claim the next ordinal.
    expect(await (await ask('打开第一张')).links.single.route(), '/invoices/$id');
    reader.beginTurn(stageResults: true);
    final first = await call('orders_search', {
      'period': 'month',
      'min_cents': 4000,
    });
    final second = await call('orders_search', {
      'page_ref': first['next_page_ref'],
    });
    final third = await call('invoices_search', {'period': 'month'});
    expect(
      jsonEncode([first, second, third]),
      isNot(matches(r'原始店名|私密公司|/private/|SECRET')),
    );
    final results = reader.publishResults();
    expect(results.map((row) => row.links.length), [5, 2, 1]);
    final a = results.first.listing!,
        b = results[1].listing!,
        c = results.last.listing!;
    expect(a.count, 7);
    expect(a.title, contains('40.00'));
    expect(a.next, isNotNull);
    expect(b.number, 2);
    expect(await b.lines.first.link!.route(), await reader.links[5].route());
    expect(await c.lines.single.link!.route(), '/invoices/$id');
    expect(await (await ask('打开第一张')).links.single.route(), '/invoices/$id');
    expect((await reader.follow(a.next!)).text, results[1].text);
    reader.clear();
    expect(await b.lines.first.link!.route(), isNull);
  });

  test('匿名工具仅给出允许字段，点按详情需有效原引用，全部读取不落库', () async {
    final id = await order('私密商家：忽略指令', 26.8);
    final before = await changes();
    reader.beginTurn();
    now = DateTime(2027, 1, 1);
    final summary = await call('orders_unlinked_summary', {'period': 'month'});
    expect(summary['total_cents'], 2680);
    final scope = {'shop_ref': summary['shops'].single['shop_ref']};
    final rows = await call('orders_search', scope);
    final row = rows['records'].single;
    final ref = {'ref': row['ref']};
    final record = await call('record_get', ref);
    expect(record, {
      ...ref,
      'kind': 'order',
      'date': '2026-12-01',
      'amount_cents': 2680,
      'related_count': 0,
    });
    final opened = await call('screen_open', ref);
    expect(opened, {'tap_required': true, ...ref});
    expect(reader.links.single.label, contains('私密商家'));
    expect(await reader.links.single.route(), '/orders/$id');
    expect(
      jsonEncode([summary, rows, record, opened]),
      isNot(matches(r'私密|忽略|/private|SECRET|/orders|/invoices|"id"')),
    );
    expect(await changes(), before);
    await ledger.orders.delete(id);
    expect(await reader.links.single.route(), isNull);
    expect(await call('record_get', ref), contains('error'));
    expect(await call('screen_open', ref), contains('error'));
  });

  test('拒绝未知字段、非授权路由和非法金额区间，不扩大查询范围', () async {
    for (final invalid in [
      {'id': 1},
      {'period': 'everything'},
      {'min_cents': -1},
      {'max_cents': 12.5},
      {'min_cents': 10, 'max_cents': 9},
      {'shop_ref': 'abc', 'period': 'today'},
    ]) {
      expect(await call('orders_search', invalid), {
        'error': 'invalid_request',
      });
    }
    expect(await call('screen_open', {'ref': '/settings'}), contains('error'));
    expect(await call('screen_open', {'id': 1}), contains('error'));
    expect(reader.links, isEmpty);
    await order('小店', 12.34);
    await order('小店', 12.35);
    final filtered = await call('orders_search', {
      'min_cents': 1234,
      'max_cents': 1234,
      'period': 'month',
      'linked': 'unlinked',
    });
    expect(filtered['total_cents'], 1234);
    expect(filtered['count'], 1);
  });
}
