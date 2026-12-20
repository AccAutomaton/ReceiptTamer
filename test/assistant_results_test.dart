import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_conversation.dart';

import 'support/ledger_performance_fixture.dart';

void main() {
  late LedgerAnswer group, detail;
  const shop = '山与海 · 社区食堂（沿江高新技术产业园区北门店）';
  setUpAll(() async {
    final db = await LedgerPerformanceFixture.open();
    addTearDown(db.close);
    for (var i = 0; i < 6; i++) {
      await db.orders.insert(
        Order(
          shopName: shop,
          amount: 99999.95 - i,
          orderDate: '2026-12-10',
          mealTime: 'lunch',
          createdAt: '2026-12-10T12:00:00',
          imagePath: '',
        ),
      );
    }
    final reader = LedgerReader(
      database: db.database,
      clock: () => DateTime(2026, 12, 10),
    );
    group = (await reader.ask('本月未关联订单'))!;
    detail = await reader.follow(group.listing!.lines.single.shop!);
  });

  testWidgets('窄屏大字的查询卡保留逐笔入口、翻页、原文和回退，不重复显示链接', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    LedgerStep? follow;
    LedgerLink? opened;
    bool rewind = false;
    Future<void> show(LedgerAnswer answer, {bool model = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: AssistantExchange(
                turn: AssistantTurn(
                  '查账',
                  model ? '模型总结内容' : answer.text,
                  local: !model,
                  usesLedger: true,
                  listing: model ? null : answer.listing,
                  reports: model ? [answer] : const [],
                  links: answer.links,
                ),
                onBefore: () {},
                onAfter: () => rewind = true,
                onOpen: (row) => opened = row,
                onFollow: (step) => follow = step,
                onReceipt: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await show(group);
    await tap(find.text(shop));
    expect(follow, same(group.listing!.lines.single.shop));
    await show(detail);
    expect(find.text('未关联'), findsNothing);
    expect(find.textContaining('未关联订单'), findsOneWidget);
    expect(find.text('午餐'), findsNWidgets(5));
    expect(find.text(detail.links.first.label), findsNothing);
    await tap(find.text('午餐').first);
    expect(opened, same(detail.links.first));
    await tap(find.text('下一页'));
    expect(follow, same(detail.listing!.next));
    await tap(find.byTooltip('查询原文与操作'));
    expect(find.text(detail.text), findsOneWidget);
    expect(find.byTooltip('复制全部'), findsOneWidget);
    await tap(find.text('保留到这里'));
    expect(rewind, isTrue);
    rewind = false;
    await show(detail, model: true);
    expect(find.text('模型总结内容'), findsOneWidget);
    expect(find.text(detail.links.first.label), findsNothing);
    expect(find.text('午餐'), findsNWidgets(5));
    await tap(find.byTooltip('查询原文与操作'));
    expect(find.text(detail.text), findsOneWidget);
    await tap(find.text('保留到这里'));
    expect(rewind, isTrue);
    expect(tester.takeException(), isNull);
  });
}
