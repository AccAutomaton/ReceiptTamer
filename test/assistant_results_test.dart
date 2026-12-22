import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/screens/assistant/chat_message.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';

void main() {
  testWidgets('查账、历史匹配和读取附件各占一行，旧记录不再展示原始数据或详情', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final rows = [
      for (var i = 0; i < 5; i++) {'shop_name': '隐藏店铺', 'name': '隐藏记录'},
    ];
    final entries = [
      for (final (tool, title, result) in <(String, String, ChatData)>[
        (
          'orders_search',
          '查询订单 · 共 5 笔',
          {'records': rows, 'total_cents': 100},
        ),
        ('invoices_search', '查询发票 · 共 0 张', {'records': []}),
        ('seller_history', '某销售方 · 历史关联 5 家店', {'shops': rows}),
        ('read_attachment', '读取 一张文件名很长的订单截图.jpg', {'text': '原始识别内容'}),
        ('read_attachment', '读取附件 · 找不到附件', {'error': '找不到附件'}),
      ])
        ChatEntry(1, DateTime.now(), 'tool', title, {
          'tool': tool,
          'args': {'name': '隐藏参数'},
          'result': result,
        }),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: Column(
              children: [
                for (final entry in entries)
                  ChatMessage(entry: entry, onFile: (_) {}, onRollback: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byType(AppCard), findsNothing);
    expect(find.text('查询订单 · 共 5 笔'), findsOneWidget);
    expect(find.text('查询发票 · 共 0 张'), findsOneWidget);
    expect(find.textContaining('5 家店'), findsOneWidget);
    expect(find.textContaining('找不到附件'), findsOneWidget);
    final labels = tester.widgetList<Text>(find.byType(Text));
    expect(labels, hasLength(entries.length));
    expect(labels.every((label) => label.maxLines == 1), isTrue);
    await tester.tap(find.text('查询订单 · 共 5 笔'));
    await tester.pumpAndSettle();
    for (final value in ['隐藏', '原始识别内容', '合计', '展开全部', '详情', '回滚到此处']) {
      expect(find.textContaining(value), findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatKit 卡片和嵌套列表原生展示，窄屏大字不显示工具详情或回滚入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final widget = {
      'type': 'Card',
      'children': [
        {'type': 'Title', 'value': '本月账单'},
        {
          'type': 'ListView',
          'children': [
            {
              'type': 'ListViewItem',
              'children': [
                {'type': 'Text', 'value': '店铺小计'},
                {'type': 'Caption', 'value': '¥30.80'},
              ],
            },
          ],
        },
      ],
    };
    final entry = ChatEntry(1, DateTime.now(), 'tool', '展示结果', {
      'tool': 'show_widget',
      'args': {'widget': jsonEncode(widget)},
      'result': {'displayed': true},
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: SingleChildScrollView(
              child: ChatMessage(
                entry: entry,
                onFile: (_) {},
                onRollback: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本月账单'), findsOneWidget);
    expect(find.text('店铺小计'), findsOneWidget);
    expect(find.text('¥30.80'), findsOneWidget);
    expect(find.text('回滚到此处'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.text('详情'), findsNothing);
    await tester.tap(find.text('本月账单'));
    await tester.pumpAndSettle();
    expect(find.textContaining('show_widget'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
