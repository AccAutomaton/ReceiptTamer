import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_attachments.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_markdown.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fakes.dart';

void main() {
  late ChatModel chat;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    chat = ChatModel();
  });
  tearDown(() => chat.dispose());
  final input = find.byKey(const ValueKey('assistant_input'));

  Future<void> open(
    WidgetTester tester, {
    double scale = 1,
    Future<List<AssistantAttachment>> Function()? pickFiles,
    MemoryChat? history,
    DateTime Function() clock = DateTime.now,
  }) async {
    final tasks = TaskHub();
    addTearDown(tasks.dispose);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.acautomaton.receipt.tamer/progress'),
      (call) async => call.method == 'permission' ? false : null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: AssistantScreen(
          adapter: chat,
          history: history ?? MemoryChat(),
          clock: clock,
          tasks: tasks,
          pickFiles: pickFiles,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('分享可在进入助手前或编辑中追加，保留文字和待办，不自动发送', (tester) async {
    final service = ShareHandlerService();
    addTearDown(service.clearPendingSharedMedia);
    final history = MemoryChat();
    const pdf = SharedMediaItem(path: '票.PDF', type: SharedMediaType.file);
    const photo = SharedMediaItem(path: '单.png', type: SharedMediaType.image);
    service.enqueueSharedMedia([pdf, photo]);
    service.assistantShares.add([pdf]);
    await open(tester, history: history);
    AssistantAttachments tray() =>
        tester.widget<AssistantAttachments>(find.byType(AssistantAttachments));
    expect(tray().items.single.name, '票.PDF');
    await tester.enterText(input, '帮我核对');
    service.assistantShares.add([photo, pdf]);
    await tester.pumpAndSettle();
    expect(tray().items.map((f) => f.name), orderedEquals(['票.PDF', '单.png']));
    expect(find.text('帮我核对'), findsOneWidget);
    tray().onRemove(tray().items.first);
    await tester.pumpAndSettle();
    expect(tray().items.single.name, '单.png');
    expect(service.pendingSharedMedia, orderedEquals([pdf, photo]));
    await service.removeItems([photo]);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantAttachments), findsNothing);
    expect(find.text('帮我核对'), findsOneWidget);
    expect(history.rows, isEmpty);
    expect(chat.requests, isEmpty);
  });

  testWidgets('连接按钮在普通和紧凑布局中各提供一个完整的读屏名称', (tester) async {
    chat.connection = null;
    for (final scale in [1.0, 1.4]) {
      await open(tester, scale: scale);
      final action = find.bySemanticsLabel('模型供应商');
      expect(action, findsOneWidget);
      expect(tester.getSemantics(action).tooltip, isEmpty);
    }
  });

  testWidgets('顶栏两侧只显示图标，模型名随选择更新，缺少展示名时回退 ID', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await open(tester, scale: 1.5);
    expect(find.text('按日期'), findsNothing);
    expect(find.text('清除上下文'), findsNothing);
    expect(find.text('模型供应商'), findsNothing);
    expect(find.text(DeepSeekAdapter.modelId), findsOneWidget);
    const name = '供应商返回的模型名称 · 长名称也保留完整读屏文本';
    chat.selectModel(
      const ModelProviderConfig(model: 'flash', displayName: name),
    );
    await tester.pumpAndSettle();
    expect(find.text(name), findsOneWidget);
    expect(find.bySemanticsLabel(name), findsOneWidget);
    expect(find.byTooltip('按日期查找').hitTestable(), findsOneWidget);
    expect(find.byTooltip('清除上下文').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('助手聊天使用普通多行输入，候选词、纠错和个性化学习交给输入法', (tester) async {
    await open(tester);
    await tester.showKeyboard(input);
    final config = tester.testTextInput.setClientArgs!;
    expect(config['inputType']['name'], 'TextInputType.multiline');
    expect(config['inputAction'], 'TextInputAction.newline');
    expect(config['obscureText'], isFalse);
    // Flutter on Android adds the visible password flag when suggestions are off.
    expect(config['enableSuggestions'], isTrue);
    expect(config['autocorrect'], isTrue);
    expect(config['enableIMEPersonalizedLearning'], isTrue);
  });

  const greeting = '欢迎回来，有什么可以帮你的？';
  testWidgets('空会话不显示欢迎页或回访问候，仍可添加附件和输入消息', (tester) async {
    await open(tester);
    expect(find.text('今天想做什么？'), findsNothing);
    expect(find.text('添加订单或发票'), findsNothing);
    expect(find.text(greeting), findsNothing);
    expect(find.byTooltip('添加图片或 PDF').hitTestable(), findsOneWidget);
    expect(input.hitTestable(), findsOneWidget);
  });

  testWidgets('超过一小时才显示一次回访分隔线，清除不重置计时，不写入历史或模型上下文', (tester) async {
    final sent = DateTime.now().subtract(const Duration(hours: 1, minutes: 1));
    var now = sent.add(const Duration(hours: 1));
    final history = MemoryChat([
      ChatEntry(1, sent, 'assistant', '已完成', {}),
      ChatEntry(2, now, 'clear', '已手动清除上下文', {}),
    ]);
    await open(tester, history: history, clock: () => now);
    expect(find.text(greeting), findsNothing);
    now = now.add(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(greeting), findsOneWidget);
    expect(history.rows, hasLength(2));
    await tester.tap(find.byTooltip('按日期查找'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text(greeting), findsNothing);
    await tester.tap(find.text('回到最新'));
    await tester.pumpAndSettle();
    expect(find.text(greeting), findsOneWidget);
    await tester.enterText(input, '继续');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text(greeting), findsNothing);
    expect(chat.requests.single.toString(), isNot(contains(greeting)));
    expect(history.rows.map((e) => e.body), isNot(contains(greeting)));
  });

  testWidgets('自然语言直接发送，清除上下文保留旧消息和日期入口', (tester) async {
    await open(tester);
    await tester.enterText(input, '把昨天的报销情况整理一下');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(chat.requests, hasLength(1));
    expect(find.text('发给 DeepSeek？'), findsNothing);
    expect(find.byTooltip('操作历史'), findsNothing);
    expect(find.byTooltip('新对话'), findsNothing);
    final clear = find.byTooltip('清除上下文');
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('确认清除上下文？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('已手动清除上下文'), findsNothing);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    final divider = find.text('已手动清除上下文');
    expect(divider, findsOneWidget);
    expect(
      tester.getCenter(divider).dx,
      closeTo(tester.getCenter(find.byType(AssistantScreen)).dx, 1),
    );
    expect(find.text('把昨天的报销情况整理一下'), findsOneWidget);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('确认清除上下文？'), findsNothing);
    expect(divider, findsOneWidget);
    final calendar = find.bySemanticsLabel('按日期查找');
    expect(calendar, findsOneWidget);
    await tester.tap(calendar);
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('回到最新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有历史时不能打开聊天日历', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('按日期查找'));
    await tester.pumpAndSettle();
    expect(find.byType(MiuixDatePicker), findsNothing);
    expect(find.text('回到最新'), findsNothing);
  });

  testWidgets('聊天日历仅可选有记录的本地日期，手动输入也不能跳到空日', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 900);
    addTearDown(tester.view.reset);
    await open(
      tester,
      history: MemoryChat([
        ChatEntry(1, DateTime(2024, 3, 10, 0, 1), 'user', '当日第一条', {}),
        ChatEntry(2, DateTime(2024, 3, 10, 23, 59), 'user', '当日最后一条', {}),
        ChatEntry(3, DateTime(2024, 3, 15, 12), 'user', '最近一条', {}),
      ]),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final calendar = find.byTooltip('按日期查找');
    final confirm = find.text('确定');
    await tap(calendar);
    expect(find.textContaining('15日 星期'), findsOneWidget);
    await tap(find.text('12'));
    expect(find.textContaining('15日 星期'), findsOneWidget);
    await tap(find.text('10'));
    await tap(confirm);
    expect(find.text('当日第一条'), findsOneWidget);
    expect(find.text('当日最后一条'), findsOneWidget);
    expect(find.text('最近一条'), findsNothing);
    await tap(calendar);
    expect(find.textContaining('10日 星期'), findsOneWidget);
    await tap(find.byTooltip('手动输入日期'));
    final field = find.byType(MiuixTextField);
    await tester.enterText(field, '2024-03-12');
    await tap(confirm);
    expect(find.text('当天没有聊天记录'), findsOneWidget);
    await tap(find.byTooltip('显示日历'));
    expect(find.text('当天没有聊天记录'), findsOneWidget);
    await tester.enterText(field, '20240315');
    await tap(confirm);
    expect(find.text('最近一条'), findsOneWidget);
    expect(find.text('当日第一条'), findsNothing);
  });

  testWidgets('翻到消息顶部再按 ID 加载旧页，保持阅读位置，日历可直接翻阅未加载的日期', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 900);
    addTearDown(tester.view.reset);
    const size = ChatHistory.pageSize;
    final first = DateTime(2025, 2, 2);
    final last = DateTime(2025, 2, 5);
    final history = MemoryChat([
      for (var i = 1; i <= 3 * size; i++)
        ChatEntry(i, i <= size + 1 ? first : last, 'user', '消息 $i', {}),
    ]);
    await open(tester, history: history, clock: () => last);
    expect(history.reads, [(before: null, day: null)]);
    final list = find.byType(ListView);
    ScrollController controller() => tester.widget<ListView>(list).controller!;
    final live = controller();
    live.jumpTo(live.position.maxScrollExtent - 80);
    await tester.pump();
    final anchor = find.text('消息 ${2 * size + 4}');
    final top = tester.getTopLeft(anchor).dy;
    await tester.pumpAndSettle();
    expect(history.reads, [
      (before: null, day: null),
      (before: 2 * size + 1, day: null),
    ]);
    expect(tester.getTopLeft(anchor).dy, closeTo(top, 1));
    await tester.tap(find.byTooltip('按日期查找'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(history.reads.last, (before: null, day: first));
    expect(find.text('消息 ${size + 1}'), findsOneWidget);
    controller().jumpTo(controller().position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(history.reads.last, (before: 2, day: first));
    controller().jumpTo(controller().position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('消息 1'), findsOneWidget);
    expect(history.reads, hasLength(4));
    await tester.tap(find.text('回到最新'));
    await tester.pumpAndSettle();
    expect(find.text('消息 ${3 * size}'), findsOneWidget);
    expect(history.reads, hasLength(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('连续查询折叠成一行，展开后按调用顺序独立查看结果，写入始终可见', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 890);
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 21);
    final history = MemoryChat([
      ChatEntry(1, now, 'tool', '查询订单 · 共 1 笔', {
        'tool': 'orders_search',
        'args': {'name': '禾记'},
        'result': {
          'records': [
            {'id': 1, 'name': '禾记小馆', 'amount_cents': 2060},
          ],
        },
      }),
      ChatEntry(2, now, 'tool', '查询发票 · 共 0 张', {
        'tool': 'invoices_search',
        'result': {'records': []},
      }),
      ChatEntry(3, now, 'tool', '历史关联', {
        'tool': 'seller_history',
        'result': {'shops': []},
      }),
      ChatEntry(4, now, 'tool', '读取 1.pdf', {'tool': 'read_attachment'}),
      ChatEntry(5, now, 'tool', '已添加发票', {
        'tool': 'add_invoice',
        'result': {'id': 2, 'kind': 'invoice', 'name': '禾记餐饮'},
      }, 'saved'),
      ChatEntry(6, now, 'tool', '查询订单 · 共 0 笔', {'tool': 'orders_search'}),
    ]);
    await open(tester, history: history, clock: () => now);
    final group = find.text('执行了 4 个查询操作');
    final first = find.text('查询订单 · 共 1 笔');
    expect(group, findsOneWidget);
    expect(first, findsNothing);
    expect(find.text('禾记餐饮'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsOneWidget);
    expect(find.text('查询订单 · 共 0 笔'), findsOneWidget);
    double gap() =>
        tester.getTopLeft(find.text('禾记餐饮')).dy - tester.getTopLeft(group).dy;
    final collapsed = gap();
    await tester.tap(group);
    await tester.pump();
    expect(gap(), closeTo(collapsed, .5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final opening = gap();
    await tester.pumpAndSettle();
    expect(opening, inExclusiveRange(collapsed, gap()));
    expect(
      tester.getTopLeft(first).dy,
      lessThan(tester.getTopLeft(find.text('读取 1.pdf')).dy),
    );
    expect(find.text('查询历史关联 · 0 家店'), findsOneWidget);
    expect(find.text('禾记小馆'), findsNothing);
    Finder rowOf(Finder label) =>
        find.ancestor(of: label, matching: find.byType(Row)).first;
    double arrowX(Finder label) => tester
        .getCenter(
          find.descendant(
            of: rowOf(label),
            matching: find.byType(RotationTransition),
          ),
        )
        .dx;
    final short = find.text('读取 1.pdf');
    expect(arrowX(short), lessThan(arrowX(first)));
    final groupGap = arrowX(group) - tester.getTopRight(group).dx;
    for (final label in [first, short]) {
      expect(
        arrowX(label) - tester.getTopRight(label).dx,
        closeTo(groupGap, .5),
      );
    }
    // The empty area after the inline arrow remains part of the tap target.
    await tester.tapAt(tester.getTopRight(rowOf(first)) + const Offset(-8, 15));
    await tester.pumpAndSettle();
    expect(find.text('商家 禾记'), findsOneWidget);
    expect(find.text('禾记小馆'), findsOneWidget);
    expect(find.text('未查到匹配的发票'), findsNothing);
    final expanded = gap();
    await tester.tap(group);
    await tester.pump();
    expect(gap(), closeTo(expanded, .5));
    await tester.pump(const Duration(milliseconds: 90));
    expect(gap(), inExclusiveRange(collapsed, expanded));
    expect(find.text('禾记小馆'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(gap(), closeTo(collapsed, .5));
    expect(first, findsNothing);
    expect(find.text('禾记小馆'), findsNothing);
    expect(history.rows, hasLength(6));
    expect(chat.requests, isEmpty);
  });

  testWidgets('跨页连续查询合并计数，跨天与清除上下文分组，长组可收起', (tester) async {
    final today = DateTime(2026, 12, 21);
    final yesterday = today.subtract(const Duration(days: 1));
    const count = ChatHistory.pageSize + 1;
    ChatEntry query(int i, DateTime time) =>
        ChatEntry(i, time, 'tool', '第 $i 次查询', {'tool': 'orders_search'});
    final history = MemoryChat([
      query(1, yesterday),
      query(2, today),
      ChatEntry(3, today, 'clear', '已手动清除上下文', {}),
      for (var i = 4; i < count + 4; i++) query(i, today),
    ]);
    await open(tester, history: history, clock: () => today);
    final group = find.text('执行了 $count 个查询操作');
    expect(history.reads, hasLength(2));
    expect(group, findsOneWidget);
    expect(find.text('第 1 次查询'), findsOneWidget);
    expect(find.text('第 2 次查询'), findsOneWidget);
    expect(find.text('第 4 次查询'), findsNothing);
    await tester.tap(group);
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(group.hitTestable(), findsOneWidget);
    expect(find.text('第 4 次查询'), findsOneWidget);
    expect(find.text('第 ${count + 3} 次查询'), findsOneWidget);
    await tester.tap(group);
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(group.hitTestable(), findsOneWidget);
    expect(find.text('第 4 次查询'), findsNothing);
  });

  testWidgets('旧清除标记仅合并同日相邻项，跨日或有消息间隔时仍显示', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 980);
    addTearDown(tester.view.reset);
    final first = DateTime(2026, 1, 2), second = DateTime(2026, 1, 3);
    const body = '已手动清除上下文';
    final history = MemoryChat([
      ChatEntry(1, first, 'clear', body, {}),
      ChatEntry(2, first, 'clear', body, {}),
      ChatEntry(3, second, 'clear', body, {}),
      ChatEntry(4, second, 'user', '新消息', {}),
      ChatEntry(5, second, 'clear', body, {}),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(adapter: chat, history: history),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(body), findsNWidgets(3));
    await tester.tap(find.byTooltip('清除上下文'));
    await tester.pumpAndSettle();
    expect(find.text('确认清除上下文？'), findsNothing);
    expect(history.rows, hasLength(5));
  });

  testWidgets('加号先弹出并排的拍照、照片与文件，取消后保留草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester, scale: 2);
    await tester.enterText(input, '午餐发票');
    final add = find.byTooltip('添加图片或 PDF');
    await tester.tap(add);
    await tester.pumpAndSettle();
    const labels = ['拍照', '照片', '文件'];
    final positions = <Offset>[];
    for (final label in labels) {
      final item = find.bySemanticsLabel(label);
      expect(item.hitTestable(), findsOneWidget);
      positions.add(tester.getCenter(item));
    }
    expect(positions[0].dx, lessThan(positions[1].dx));
    expect(positions[1].dx, lessThan(positions[2].dx));
    expect(positions.map((p) => p.dy).toSet(), hasLength(1));
    await tester.tapAt(const Offset(32, 48));
    await tester.pumpAndSettle();
    expect(find.text('拍照'), findsNothing);
    expect(find.text('午餐发票'), findsOneWidget);
    expect(add.hitTestable(), findsOneWidget);
    expect(chat.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('加号可同时选择 PDF 与图片且附件按路径去重', (tester) async {
    await open(
      tester,
      pickFiles: () async => const [
        AssistantAttachment('/cache/private.pdf'),
        AssistantAttachment('/cache/order.PNG'),
        AssistantAttachment('/cache/private.pdf'),
      ],
    );
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.text('附件 · 2 份'), findsOneWidget);
    await tester.tap(find.byTooltip('移除order.PNG'));
    await tester.pumpAndSettle();
    expect(find.text('附件 · 1 份'), findsOneWidget);
  });

  testWidgets('跨选择器同一原件只保留一份，同名不同内容同时保留', (tester) async {
    final selections = [
      [const AssistantAttachment('/gallery/35.jpg').recorded('original')],
      [
        const AssistantAttachment('/files/order.jpg').recorded('original'),
        const AssistantAttachment('/other/35.jpg').recorded('another'),
      ],
    ];
    await open(tester, pickFiles: () async => selections.removeAt(0));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('添加图片或 PDF'));
      await tester.pumpAndSettle();
    }
    expect(find.text('已跳过 1 份重复附件'), findsOneWidget);
    expect(find.text('附件 · 2 份'), findsOneWidget);
    expect(find.byTooltip('移除附件 1 · 35.jpg'), findsOneWidget);
    expect(find.byTooltip('移除附件 2 · 35.jpg'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('分批追加混合附件不撑高输入区，取消保留草稿，清空仅移除待发送附件', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.reset);
    final batches = [
      const [AssistantAttachment('/cache/首张.png')],
      [
        const AssistantAttachment('/cache/首张.png'),
        for (var i = 1; i < 152; i++)
          AssistantAttachment('/cache/第$i份.${i.isEven ? 'jpg' : 'pdf'}'),
      ],
      <AssistantAttachment>[],
    ];
    await open(tester, pickFiles: () async => batches.removeAt(0));
    await tester.enterText(input, '一起整理');
    Future<void> add() async {
      await tester.tap(find.byTooltip('添加图片或 PDF'));
      await tester.pumpAndSettle();
    }

    await add();
    final first = tester.getRect(find.text('附件 · 1 份'));
    await add();
    final total = find.text('附件 · 152 份');
    expect(tester.getCenter(total).dy, first.center.dy);
    expect(find.byTooltip('移除第151份.pdf'), findsNothing);
    expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
    await add();
    await tester.drag(find.byTooltip('移除首张.png'), const Offset(-360, 0));
    await tester.pumpAndSettle();
    expect(total.hitTestable(), findsOneWidget);
    await tester.tap(total);
    await tester.pumpAndSettle();
    expect(find.text('第1份.pdf'), findsOneWidget);
    expect(find.text('第151份.pdf'), findsNothing);
    await tester.tap(find.byTooltip('移除第1份.pdf').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('第1份.pdf'), findsNothing);
    expect(find.text('第2份.jpg'), findsOneWidget);
    await tester.tap(find.text('清空附件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('附件 · '), findsNothing);
    expect(find.text('一起整理'), findsOneWidget);
    expect(chat.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('历史消息的多份原件折叠为一行，可展开查看且不能移除', (tester) async {
    final history = MemoryChat([
      ChatEntry(1, DateTime.now(), 'user', '整理这批', {
        'files': [
          {'name': '图片.jpg', 'pdf': false},
          {'name': '发票.pdf', 'pdf': true},
        ],
      }),
    ]);
    await open(tester, history: history);
    expect(find.text('发票.pdf'), findsNothing);
    await tester.tap(find.text('附件 · 2 份'));
    await tester.pumpAndSettle();
    expect(find.text('图片.jpg'), findsOneWidget);
    expect(find.text('发票.pdf'), findsOneWidget);
    expect(find.text('清空附件'), findsNothing);
    expect(find.byTooltip('移除发票.pdf'), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('发票.pdf'), findsNothing);
  });

  testWidgets('紧凑屏大字和键盘弹出时保留输入及发送入口', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await open(tester, scale: 2);
    expect(tester.takeException(), isNull);
    await tester.enterText(input, '草稿');
    tester.view.viewInsets = const FakeViewPadding(bottom: 332);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('草稿'), findsOneWidget);
    expect(tester.getBottomRight(input).dy, lessThan(308));
    expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
  });

  testWidgets('短横屏可添加附件，切换键盘和旋转不吞换行或草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await open(
      tester,
      scale: 1.85,
      pickFiles: () async => const [
        AssistantAttachment('/cache/票据.pdf'),
        AssistantAttachment('/cache/订单.jpg'),
      ],
    );
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('附件 · 2 份').hitTestable(), findsOneWidget);
    final field = tester.widget<TextField>(input);
    final controller = field.controller!;
    expect(tester.getCenter(input).dy, lessThan(90));
    for (final size in [const Size(548, 274), const Size(640, 320)]) {
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPadding);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetViewPadding);
      await tester.pumpAndSettle();
      expect(find.byTooltip('添加图片或 PDF').hitTestable(), findsOneWidget);
      expect(input.hitTestable(), findsOneWidget);
    }
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    await tester.tap(input);
    tester.view.viewInsets = const FakeViewPadding(bottom: 238);
    await tester.pumpAndSettle();
    const first = '第一行\n第二行\n第三行';
    await tester.enterText(input, first);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(input).dy, greaterThanOrEqualTo(0));
    expect(tester.getBottomLeft(input).dy, lessThanOrEqualTo(82));
    expect(controller.text, first);
    expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, first);
    expect(tester.takeException(), isNull);
    expect(chat.requests, isEmpty);
  });

  for (final stop in [true, false]) {
    testWidgets(stop ? '中途停止丢弃草稿和迟到片段，用户可继续' : '分片只更新一条回复，结束后保存并开放复制', (
      tester,
    ) async {
      final history = MemoryChat();
      final finish = Completer<ChatData>();
      late void Function(ChatData) emit;
      chat.stream = (write) {
        emit = write;
        write({'content': '这次'});
        return finish.future;
      };
      await open(tester, history: history);
      await tester.enterText(input, '请核对');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final reply = find.byType(AssistantMarkdown);
      expect(tester.widget<AssistantMarkdown>(reply).source, '这次');
      expect(find.byTooltip('复制回复'), findsNothing);
      expect(history.rows.map((e) => e.kind), ['user']);
      emit({'content': '共 **2 笔**。'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.widget<AssistantMarkdown>(reply).source, '这次共 **2 笔**。');
      if (stop) {
        await tester.tap(find.byTooltip('停止'));
        await tester.pumpAndSettle();
        expect(reply, findsNothing);
        expect(find.text('已停止'), findsOneWidget);
        expect(find.text('继续'), findsOneWidget);
        emit({'content': '迟到的片段'});
      }
      finish.complete({'finish_reason': 'stop'});
      await tester.pumpAndSettle();
      expect(history.rows.map((e) => e.kind), [
        'user',
        stop ? 'error' : 'assistant',
      ]);
      expect(find.byTooltip('停止'), findsNothing);
      expect(chat.requests, hasLength(1));
      if (stop) {
        expect(reply, findsNothing);
      } else {
        expect(reply, findsOneWidget);
        expect(tester.widget<AssistantMarkdown>(reply).source, '这次共 **2 笔**。');
        expect(history.rows.last.body, '这次共 **2 笔**。');
        expect(find.byTooltip('复制回复'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final readHistory in [false, true]) {
    testWidgets(
      readHistory ? '回复中上滑查看旧消息不会被结束事件强拉到底' : '从展开的旧查询发送多行消息，流式结束后最后一行留在输入框上方',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(400, 890);
        addTearDown(tester.view.reset);
        final now = DateTime.now();
        final history = MemoryChat([
          for (var i = 1; i <= 9; i++)
            ChatEntry(i, now, 'assistant', '核对历史 $i\n订单和发票均已关联。\n共核对 4 条。', {}),
          for (var i = 10; i <= 11; i++)
            ChatEntry(i, now, 'tool', '查询订单 $i', {
              'tool': 'orders_search',
              'result': {
                'records': [
                  {'id': i, 'name': '门店', 'amount_cents': 1000},
                ],
              },
            }),
          ChatEntry(12, now, 'assistant', '前一条长回复\n' * 10, {}),
        ]);
        final finish = Completer<ChatData>();
        late void Function(ChatData) emit;
        chat.stream = (write) {
          emit = write;
          write({'content': '统计结果\n'});
          return finish.future;
        };
        await open(tester, history: history);
        final list = find.byType(ListView).first;
        await tester.tap(find.text('执行了 2 个查询操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('查询订单 10'));
        await tester.pumpAndSettle();
        await tester.enterText(input, '请读取已提交的账本。\n核对这个月的实付。\n只读。');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('发送'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        emit({'content': '午餐 8 笔。\n\n晚餐 8 笔。\n\n合计 16 笔。'});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final scroller = tester.widget<ListView>(list).controller!;
        final anchor = find.text('执行了 2 个查询操作');
        double? readingY;
        if (readHistory) {
          await tester.drag(list, const Offset(0, 370));
          await tester.pump(const Duration(milliseconds: 500));
          expect(scroller.offset, greaterThan(60));
          readingY = tester.getTopLeft(anchor).dy;
          emit({'content': '\n\n已核对全部记录。\n\n共计 ¥503.42。'});
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getTopLeft(anchor).dy, closeTo(readingY, 1));
        } else {
          // A shrinking multiline composer can adjust pixels without a user drag.
          scroller.jumpTo(45);
        }
        finish.complete({'finish_reason': 'stop'});
        await tester.pumpAndSettle();
        if (readHistory) {
          expect(scroller.offset, greaterThan(60));
          expect(tester.getTopLeft(anchor).dy, closeTo(readingY!, 1));
        } else {
          expect(scroller.offset, closeTo(0, 1));
          final end = find.byWidgetPredicate(
            (w) => w is AssistantMarkdown && w.source.endsWith('合计 16 笔。'),
          );
          expect(
            tester.getBottomLeft(end).dy,
            lessThan(tester.getTopLeft(input).dy),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
