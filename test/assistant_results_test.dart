import 'dart:convert';
import 'package:dart_agent_core/dart_agent_core.dart' show PlanStep, StepStatus;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/screens/assistant/chat_message.dart';
import 'package:receipt_tamer/presentation/screens/assistant/chat_query.dart';
import 'package:receipt_tamer/presentation/screens/assistant/chat_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';

void main() {
  testWidgets('查询默认单行，旧记录只在展开后展示可读参数和前两条结果', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final rows = [
      for (var i = 0; i < 5; i++) {'shop_name': '店铺$i', 'name': '记录$i'},
    ];
    final entries = [
      for (final (tool, title, result) in <(String, String, ChatData)>[
        (
          'orders_search',
          '查询订单 · 共 5 笔',
          {'count': 5, 'records': rows, 'total_cents': 100},
        ),
        ('invoices_search', '查询发票 · 共 0 张', {'records': []}),
        ('seller_history', '某销售方 · 历史关联 5 家店', {'shops': rows}),
        ('read_attachment', '读取 一张文件名很长的订单截图.jpg', {'text': '原始识别内容'}),
        ('read_attachment', '读取附件 · 找不到附件', {'error': '找不到附件'}),
      ])
        ChatEntry(1, DateTime.now(), 'tool', title, {
          'tool': tool,
          'args': {'name': '小馆', 'linked': 'no', 'min_cents': 50},
          'result': result,
        }),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final entry in entries)
                    ChatMessage(
                      entry: entry,
                      onFile: (_) {},
                      onRollback: () {},
                    ),
                ],
              ),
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
    for (final value in ['记录0', '小馆', '原始识别内容', '合计', '查看全部']) {
      expect(find.textContaining(value), findsNothing);
    }
    final arrow = find
        .byWidgetPredicate(
          (w) => w is HyperIcon && w.icon == Icons.chevron_left,
        )
        .first;
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RotationTransition>(
            find
                .ancestor(of: arrow, matching: find.byType(RotationTransition))
                .first,
          )
          .turns
          .value,
      -.25,
    );
    expect(find.textContaining('商家 小馆'), findsOneWidget);
    expect(find.textContaining('不低于 ¥0.50'), findsOneWidget);
    expect(find.textContaining('未关联'), findsOneWidget);
    expect(find.text('合计 ¥1.00'), findsOneWidget);
    expect(find.byType(AppCard), findsNWidgets(2));
    expect(find.text('记录2'), findsNothing);
    expect(find.byTooltip('回滚到此处'), findsNothing);
    expect(find.textContaining('min_cents'), findsNothing);
    await tester.ensureVisible(find.text('查看全部'));
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('订单 · 5 笔'), findsOneWidget);
    expect(find.text('记录2'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(arrow);
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(find.byType(AppCard), findsNothing);
    expect(find.text('查看全部'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final offset in [0.0, 380.0]) {
    testWidgets('反向消息流在偏移 $offset 处展开让出输入框，收起后标题保持可见', (tester) async {
      final entry = ChatEntry(2, DateTime.now(), 'tool', '查询订单', {
        'tool': 'orders_search',
        'args': {'start_date': '2026-06-03', 'end_date': '2026-06-03'},
        'result': {
          'records': [
            for (var i = 1; i <= 3; i++)
              {
                'id': i,
                'name': '商户 $i',
                'amount_cents': 4000,
                'delivery_cents': 200,
                'billable_cents': 3800,
              },
          ],
        },
      });
      const clearance = 130.0;
      final scroll = ChatScrollController(initialScrollOffset: offset);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ListView(
              reverse: true,
              controller: scroll,
              children: [
                SizedBox(height: clearance + 40 + offset),
                ChatMessage(
                  entry: entry,
                  bottomClearance: clearance,
                  onFile: (_) {},
                ),
                const SizedBox(height: 600),
              ],
            ),
          ),
        ),
      );
      final header = find.text('查询订单');
      final original = tester.getTopLeft(header).dy;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('2026年6月3日'), findsOneWidget);
      expect(find.text('配送费 ¥2.00 · 可开票 ¥38.00'), findsNWidgets(2));
      expect(
        tester.getBottomLeft(find.text('查看全部')).dy,
        lessThan(tester.getBottomLeft(find.byType(ListView)).dy - clearance),
      );
      final top = tester.getTopLeft(header).dy;
      expect(top, greaterThan(0));
      await tester.tap(header);
      await tester.pumpAndSettle();
      // At the end of the feed there is no further scroll extent to anchor to.
      expect(
        tester.getTopLeft(header).dy,
        closeTo(offset == 0 ? original : top, 1),
      );
      expect(find.byType(AppCard), findsNothing);
    });
  }

  testWidgets('上下空间充足时查询标题逐帧稳定，动画中再次点击可原位反向', (tester) async {
    final scroll = ChatScrollController(initialScrollOffset: 350);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            controller: scroll,
            reverse: true,
            children: [
              const SizedBox(height: 660),
              ChatMessage(
                entry: ChatEntry(3, DateTime.now(), 'tool', '查看发票', {
                  'tool': 'invoices_search',
                  'result': {
                    'records': [
                      {'id': 1, 'name': '青禾', 'amount_cents': 5200},
                    ],
                  },
                }),
                bottomClearance: 100,
                onFile: (_) {},
              ),
              const SizedBox(height: 700),
            ],
          ),
        ),
      ),
    );
    final row = find.text('查看发票');
    final top = tester.getTopLeft(row).dy;
    final box = find.byType(ChatMessage);
    double height() => tester.getSize(box).height;
    final collapsed = height();
    await tester.tap(row);
    await tester.pump();
    expect(height(), closeTo(collapsed, .5));
    await tester.pump();
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(row).dy, closeTo(top, .5));
    }
    final midway = height();
    expect(midway, greaterThan(collapsed));
    await tester.tap(row);
    await tester.pump();
    expect(height(), closeTo(midway, .5));
    await tester.pump(const Duration(milliseconds: 40));
    expect(height(), inExclusiveRange(collapsed, midway));
    await tester.pumpAndSettle();
    expect(height(), closeTo(collapsed, .5));
    expect(tester.getTopLeft(row).dy, closeTo(top, .5));
    expect(find.text('青禾'), findsNothing);
  });

  testWidgets('空结果、历史关联与附件按工具展示，附件可点开原件', (tester) async {
    ChatData? preview;
    final files = {
      'name': '凭证.pdf',
      'pdf': true,
      'text': '识别到的内容',
      'file_id': 'internal-id',
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                for (final (tool, label, result)
                    in <(String, String, ChatData)>[
                      ('invoices_search', '查询发票', {'records': [], 'count': 0}),
                      (
                        'seller_history',
                        '关联',
                        {
                          'shops': [
                            {
                              'shop_name': '禾记',
                              'invoice_count': 2,
                              'order_count': 3,
                              'paid_cents': 3040,
                              'latest': '2026-06-12',
                            },
                          ],
                        },
                      ),
                      ('read_attachment', '读取附件', files),
                    ])
                  ChatMessage(
                    entry: ChatEntry(1, DateTime.now(), 'tool', label, {
                      'tool': tool,
                      'args': {'seller': '禾记有限公司', 'file_id': 'internal-id'},
                      'result': result,
                    }),
                    onFile: (file) => preview = file,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    for (final text in ['查询发票', '查询历史关联 · 1 家店', '读取附件']) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }
    expect(find.text('未查到匹配的发票'), findsOneWidget);
    expect(find.textContaining('禾记有限公司'), findsOneWidget);
    expect(find.text('2 张发票 · 3 笔订单'), findsOneWidget);
    expect(find.text('¥30.40'), findsOneWidget);
    expect(find.text('最近开票 2026年6月12日'), findsOneWidget);
    expect(find.text('识别到的内容'), findsOneWidget);
    expect(find.textContaining('internal-id'), findsNothing);
    expect(find.text('查看全部'), findsNothing);
    await tester.tap(find.text('凭证.pdf'));
    expect(preview, files);
  });

  testWidgets('写入与查询结果点卡片进入对应的单据，跨页只在查看全部时读取', (tester) async {
    var reads = 0;
    final query = ChatEntry(1, DateTime.now(), 'tool', '查询发票', {
      'tool': 'invoices_search',
      'args': {'offset': 20},
      'result': {
        'count': 21,
        'records': [
          {'id': 1, 'name': '老店'},
        ],
      },
    });
    final write = ChatEntry(2, DateTime.now(), 'tool', '旧的纯文本', {
      'tool': 'add_order',
      'args': {'meal': 'dinner'},
      'result': {
        'id': 64,
        'kind': 'order',
        'name': '面馆',
        'amount_cents': 2750,
        'date': '2026-07-11',
      },
    }, 'saved');
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Column(
              children: [
                ChatMessage(
                  entry: query,
                  onFile: (_) {},
                  onAllResults: (entry) async {
                    expect(entry, same(query));
                    reads++;
                    return {
                      'records': [
                        {'id': 9, 'name': '新店'},
                      ],
                    };
                  },
                ),
                ChatMessage(
                  entry: write,
                  onFile: (_) {},
                  onRollback: () => fail('不应触发回滚'),
                ),
              ],
            ),
          ),
        ),
        GoRoute(
          path: '/:type/:id',
          builder: (_, state) => Scaffold(body: Text(state.uri.path)),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router, theme: AppTheme.lightTheme),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧的纯文本'), findsNothing);
    expect(find.text('¥27.50'), findsOneWidget);
    expect(find.text('2026年7月11日 · 晚餐'), findsOneWidget);
    await tester.tap(find.text('面馆'));
    await tester.pumpAndSettle();
    expect(find.text('/orders/64'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('查询发票'));
    await tester.pumpAndSettle();
    expect(find.text('老店'), findsOneWidget);
    expect(reads, 0);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.text('当前发票 · 1 张'), findsOneWidget);
    await tester.tap(find.text('新店'));
    await tester.pumpAndSettle();
    expect(find.text('/invoices/9'), findsOneWidget);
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

  testWidgets('回忆聊天沿用查询折叠和两条预览，原生快照 ID 不展示', (tester) async {
    final entry = ChatEntry(1, DateTime(2026), 'tool', '查找之前的对话 · 3 条', {
      'tool': 'retrieve_memory',
      'args': {'offset': 2, 'limit': 3, 'snapshot_id': 'episode_private'},
      'result': {
        'records': [
          for (final i in [1, 2, 3]) {'label': '我', 'text': '单据线索 $i'},
        ],
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatMessage(entry: entry, onFile: (_) {}, onRollback: () {}),
          ),
        ),
      ),
    );
    expect(find.text('单据线索 1'), findsNothing);
    await tester.tap(find.text(entry.body));
    await tester.pumpAndSettle();
    expect(find.text('单据线索 2'), findsOneWidget);
    expect(find.text('单据线索 3'), findsNothing);
    expect(find.textContaining('episode_private'), findsNothing);
    expect(find.byTooltip('回滚到此处'), findsNothing);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('单据线索 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('保存和忘记只显示回执，偏好查询可展开，不混入账本回滚', (tester) async {
    final entries = [
      for (final (id, tool, body) in [
        (1, 'remember', '已记住 · 订单金额用实付'),
        (2, 'recall', '查询偏好 · 1 条'),
        (3, 'forget', '已忘记 · 订单金额'),
      ])
        ChatEntry(id, DateTime(2026), 'tool', body, {
          'tool': tool,
          'args': {'key': '订单金额'},
          'result': {
            'records': [
              {'label': '订单金额', 'text': '订单金额用实付'},
            ],
          },
        }),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              for (final entry in entries)
                ChatMessage(entry: entry, onFile: (_) {}, onRollback: () {}),
            ],
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ChatQuery),
        matching: find.byType(RotationTransition),
      ),
      findsOneWidget,
    );
    expect(find.text('已记住 · 订单金额用实付'), findsOneWidget);
    expect(find.text('已忘记 · 订单金额'), findsOneWidget);
    expect(find.text('订单金额用实付'), findsNothing);
    await tester.tap(find.text('查询偏好 · 1 条'));
    await tester.pumpAndSettle();
    expect(find.text('订单金额用实付'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsNothing);
    expect(find.textContaining('remember'), findsNothing);
  });

  testWidgets('窄屏大字时复杂计划只占一行，展开可核对，收起不残留工具名或按钮', (tester) async {
    tester.view.physicalSize = const Size(300, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: SingleChildScrollView(
              child: ChatProgress(
                stage: '思考中',
                steps: [
                  PlanStep(
                    description: 'orders_search',
                    status: StepStatus.completed,
                  ),
                  PlanStep(
                    description: '判断配送费差额和两笔跨月外卖订单是否能关联',
                    status: StepStatus.inProgress,
                  ),
                  PlanStep(description: '等用户确认'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('1/3'), findsOneWidget);
    expect(find.text('等用户确认'), findsNothing);
    await tester.tap(find.text('1/3'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('等用户确认'), findsOneWidget);
    expect(find.text('查询订单'), findsOneWidget);
    expect(find.text('orders_search'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('1/3'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('等用户确认'), findsNothing);
  });

  for (final (legacy, archived) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    final scenario = archived
        ? '合并后的只读回执'
        : legacy
        ? '旧回执补读单笔'
        : '合开回执快照';
    testWidgets('$scenario展示真实开票方与各店名，可打开原单据', (tester) async {
      var reads = 0;
      final kind = archived ? ChatEntry.archivedChangeKind : 'tool';
      final entry = ChatEntry(8, DateTime(2026), kind, '已关联', {
        'tool': 'link_orders',
        'result': {
          'invoice_id': 62,
          'invoice_cents': 4080,
          'order_ids': legacy ? [164] : [164, 165],
          'names': legacy ? ['南街店'] : ['南街店', '北街店'],
          'paid_cents': legacy ? 4080 : 4380,
          if (!legacy) ...{
            'seller_name': '禾田餐饮有限公司',
            'order_cents': [2130, 2250],
            'order_times': {
              '165': {'date': '2026-07-01', 'meal': 'lunch'},
              '164': {'date': '2026-06-30', 'meal': 'dinner'},
            },
          },
        },
      }, archived ? null : 'receipt');
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: ChatMessage(
                entry: entry,
                onFile: (_) {},
                onRollback: () {},
                invoiceSeller: (id) async {
                  reads++;
                  expect(id, 62);
                  return '禾田餐饮有限公司';
                },
              ),
            ),
          ),
          GoRoute(
            path: '/:type/:id',
            builder: (_, s) => Scaffold(body: Text(s.uri.path)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router, theme: AppTheme.lightTheme),
      );
      await tester.pumpAndSettle();
      expect(reads, 0);
      final label = legacy ? '已关联 1 笔订单' : '已关联 2 笔订单';
      expect(find.byTooltip('回滚到此处'), archived ? findsNothing : findsOneWidget);
      expect(find.text('票面 ¥40.80'), findsOneWidget);
      expect(find.text(legacy ? '实付 ¥40.80' : '实付 ¥43.80'), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(reads, legacy ? 1 : 0);
      final invoice = find.text('发票 #62').hitTestable();
      expect(invoice, findsOneWidget);
      expect(find.text('禾田餐饮有限公司'), findsOneWidget);
      expect(find.text('南街店'), findsWidgets);
      if (!legacy) {
        expect(find.text('北街店'), findsOneWidget);
        expect(find.text('¥22.50'), findsOneWidget);
        expect(find.text('2026年6月30日 · 晚餐'), findsOneWidget);
        expect(find.text('2026年7月1日 · 午餐'), findsOneWidget);
      }
      await tester.tap(invoice);
      await tester.pumpAndSettle();
      expect(find.text('/invoices/62'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('订单 #164'));
      await tester.pumpAndSettle();
      expect(find.text('/orders/164'), findsOneWidget);
    });
  }

  testWidgets('统计折叠、月份与合开详情采用可读的双条预览，大字可查看全部', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 810);
    addTearDown(tester.view.reset);
    const label = '统计订单 · 15 笔 · ¥1255.50';
    const visibleLabel = '订单按月份统计 · 15 笔 · ¥1255.50';
    final entries = [
      ChatEntry(1, DateTime(2026), 'tool', label, {
        'tool': 'ledger_statistics',
        'args': {'kind': 'order', 'group_by': 'month', 'meal': 'lunch'},
        'result': {
          'count': 15,
          'group_count': 3,
          'total_cents': 125550,
          'records': [
            for (final m in ['07', '06', '05'])
              {'label': '2026-$m', 'count': 5, 'total_cents': 41850},
          ],
        },
      }),
      ChatEntry(2, DateTime(2026), 'tool', '查看发票 #5', {
        'tool': 'get_record',
        'args': {'kind': 'invoice', 'id': 5},
        'result': {
          'count': 3,
          'records': [
            {'kind': 'invoice', 'id': 5, 'name': '禾田餐饮', 'original': 'pdf'},
            {'kind': 'order', 'id': 12, 'name': '东区小馆'},
            {'kind': 'order', 'id': 13, 'name': '西区小馆'},
          ],
        },
      }),
    ];
    expect(groupChatQueries(entries), hasLength(1));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            children: [
              ChatQuery(entries: entries, bottomClearance: 0, onFile: (_) {}),
            ],
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('执行了 2 个查询操作');
    await tap(visibleLabel);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('2026年7月 · 5 笔'), findsOneWidget);
    expect(find.text('¥418.50'), findsNWidgets(2));
    expect(find.text('2026年5月 · 5 笔'), findsNothing);
    expect(find.byType(AppCard), findsNothing);
    await tap('查看全部');
    expect(find.text('订单统计 · 3 组'), findsOneWidget);
    expect(find.text('2026年5月 · 5 笔'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tap(visibleLabel);
    await tap('查看发票 #5');
    expect(find.text('发票 #5'), findsOneWidget);
    expect(find.text('发票编号 #5'), findsNothing);
    expect(find.text('订单 #12'), findsOneWidget);
    expect(find.text('西区小馆'), findsNothing);
    expect(find.text('PDF 原件'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('查重展示证据、附件名和处理状态，查看全部仍可预览，不显示文件 ID', (tester) async {
    final files = [
      for (var i = 1; i <= 3; i++)
        {
          'file_id': 'identifier$i',
          'name': '票据$i.pdf',
          'pdf': true,
          'ext': '.pdf',
          'status': i == 1
              ? 'recorded'
              : i == 3
              ? 'review'
              : 'read',
          if (i == 1) ...{'kind': 'invoice', 'id': 7},
        },
    ];
    final entries = [
      ChatEntry(1, DateTime(2026), 'tool', '检查重复 · 1 个匹配', {
        'tool': 'find_duplicates',
        'args': {},
        'result': {
          'count': 1,
          'records': [
            {
              'source': '票据1.pdf',
              'reason': '同号但金额不同',
              'kind': 'invoice',
              'id': 7,
              'name': '销售方',
              'amount_cents': 4500,
            },
          ],
        },
      }),
      ChatEntry(2, DateTime(2026), 'tool', '查询附件 · 3 份', {
        'tool': 'list_attachments',
        'args': {},
        'result': {'count': 3, 'review_count': 1, 'records': files},
      }),
    ];
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ChatQuery(
                entries: groupChatQueries(entries).single,
                bottomClearance: 0,
                onFile: (file) => selected = file['file_id'],
              ),
            ],
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('执行了 2 个查询操作 · 需核对');
    await tap('检查重复 · 1 个匹配');
    expect(find.text('发票 #7'), findsOneWidget);
    expect(find.textContaining('票据1.pdf · 同号但金额不同'), findsOneWidget);
    await tap('检查重复 · 1 个匹配');
    await tap('查询附件 · 3 份');
    expect(find.text('PDF 文档 · 已录入发票 #7'), findsOneWidget);
    expect(find.text('PDF 文档 · 待核对'), findsOneWidget);
    expect(find.text('票据2.pdf'), findsNothing);
    await tap('查看全部');
    expect(find.text('附件 · 3 份'), findsOneWidget);
    expect(find.textContaining('identifier'), findsNothing);
    expect(find.byTooltip('回滚到此处'), findsNothing);
    await tap('票据2.pdf');
    expect(selected, 'identifier2');
  });

  testWidgets('分页查重按需展开当时的匹配和未核对项，不标为当前账本', (tester) async {
    final records = [
      for (var i = 1; i <= 70; i++)
        {'kind': 'order', 'id': i, 'name': '店铺$i', 'amount_cents': 2000},
    ];
    final entry = ChatEntry(2, DateTime(2026), 'tool', '检查重复 · 70 个匹配', {
      'tool': 'find_duplicates',
      'pages': true,
      'args': {'offset': 69},
      'result': {
        'count': 70,
        'records': [records.last],
        'failed': ['缺失.pdf'],
      },
    });
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ChatQuery(
                entries: [entry],
                bottomClearance: 0,
                onFile: (_) {},
                onAllResults: (item) async {
                  expect(item, same(entry));
                  reads++;
                  return {
                    'count': 70,
                    'records': records,
                    'failed': ['缺失.pdf'],
                  };
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text(entry.body));
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(find.text('店铺70'), findsOneWidget);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.text('查重结果 · 71 条'), findsOneWidget);
    expect(find.text('店铺1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未核对的多份附件也遵守两条预览上限，可以展开查看全部', (tester) async {
    final entry = ChatEntry(1, DateTime(2026), 'tool', '检查重复 · 4 份未核对', {
      'tool': 'find_duplicates',
      'args': {},
      'result': {
        'records': [],
        'count': 0,
        'failed': ['甲.pdf', '乙.png', '丙.pdf', '丁.pdf'],
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ChatQuery(entries: [entry], bottomClearance: 0, onFile: (_) {}),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text(entry.body));
    await tester.pumpAndSettle();
    expect(find.textContaining('未能核对'), findsNWidgets(2));
    expect(find.textContaining('丙.pdf'), findsNothing);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('查重结果 · 4 条'), findsOneWidget);
    expect(find.textContaining('丙.pdf'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsNothing);
  });

  testWidgets('未知类型保留中文回执，异常和损坏组件不暴露协议，只有真实提交保留回滚', (tester) async {
    final time = DateTime(2026);
    final entries = [
      ChatEntry(1, time, 'tool', '已核对 5 家店的账目', {
        'tool': 'future_tool',
        'result': {'count': 5},
      }),
      ChatEntry(2, time, 'tool', 'future_tool {"params":"原始参数"}', {
        'tool': 'future_tool',
        'result': {'error': 'StackTrace'},
      }),
      ChatEntry(3, time, 'tool', 'future_tool', {
        'tool': 'future_tool',
        'result': {'count': 0},
      }),
      ChatEntry(4, time, 'tool', 'show_widget', {
        'tool': 'show_widget',
        'args': {'widget': '{"Card":'},
        'result': {'displayed': true},
      }),
      ChatEntry(5, time, 'tool', 'future_write', {
        'tool': 'future_write',
        'result': {'id': 3},
      }, 'committed'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              for (final e in entries)
                ChatMessage(entry: e, onFile: (_) {}, onRollback: () {}),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    for (final label in [
      '已核对 5 家店的账目',
      '操作未完成',
      '没有匹配的结果',
      '这条展示结果暂时无法打开',
      '已更新账本',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    for (final text in [
      '已添加',
      'future_',
      '原始参数',
      'StackTrace',
      'show_widget',
      'Card',
    ]) {
      expect(find.textContaining(text), findsNothing);
    }
    expect(find.byTooltip('回滚到此处'), findsOneWidget);
  });

  testWidgets('模型汇总中的长列表同样只预览两条，查看全部不产生账本动作', (tester) async {
    final message = ChatEntry(1, DateTime(2026), 'tool', '展示结果', {
      'tool': 'show_widget',
      'result': {'displayed': true},
      'args': {
        'widget': jsonEncode({
          'type': 'Card',
          'children': [
            {'type': 'Title', 'value': '午餐支出'},
            {
              'type': 'ListView',
              'children': [
                for (final i in [1, 2, 3, 4])
                  {
                    'type': 'ListViewItem',
                    'children': [
                      {'type': 'Text', 'value': '店铺 $i'},
                    ],
                  },
              ],
            },
          ],
        }),
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ChatMessage(entry: message, onFile: (_) {}),
        ),
      ),
    );
    expect(find.text('午餐支出'), findsOneWidget);
    expect(find.textContaining('店铺'), findsNWidgets(2));
    expect(find.text('店铺 3'), findsNothing);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('全部结果 · 4 条'), findsOneWidget);
    expect(find.text('店铺 4'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsNothing);
  });

  testWidgets('单份查重按文件区分，过长文件名保留首尾，展开只出现一次完整来源', (tester) async {
    const long = '订单20261218-🏠-青禾小馆（科技园分店）-01.png';
    final entries = [
      for (final (i, name) in ['原件.pdf', long].indexed)
        ChatEntry(i + 1, DateTime(2026), 'tool', '检查重复 · 1 个匹配', {
          'tool': 'find_duplicates',
          'args': {'file_id': 'local-id-$i'},
          'result': {
            'source': name,
            'count': 1,
            'records': [
              {
                'kind': i == 0 ? 'invoice' : 'order',
                'id': i + 1,
                'name': '青禾小馆',
                'source': name,
                'reason': '附件内容相同',
              },
            ],
          },
        }),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ChatQuery(entries: entries, bottomClearance: 0, onFile: (_) {}),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('执行了 2 个查询操作'));
    await tester.pumpAndSettle();
    expect(find.text('查重 原件.pdf · 1 个匹配'), findsOneWidget);
    expect(find.textContaining('…'), findsOneWidget);
    await tester.tap(find.textContaining('-01.png'));
    await tester.pumpAndSettle();
    expect(find.textContaining(long), findsOneWidget);
    expect(find.text('附件内容相同'), findsOneWidget);
    expect(find.textContaining('local-id-'), findsNothing);
  });
}
