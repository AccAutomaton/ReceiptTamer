import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';

class _ReviewJournal extends AssistantJournal {
  final dismissed = <String>[];
  @override
  Future<LedgerSnapshot> snapshot() async => const LedgerSnapshot('test', 1);
  @override
  Future<List<PairPreview>> savedPreview(LinkBatch batch) async {
    final day = DateTime(2026, 12, 8);
    return [
      PairPreview(
        PairItem(7, '示例销售方', 1000, day),
        [
          PairChoice([PairItem(1, '小铺', 1000, day)], 0, false, 0, false, 0),
        ],
        complete: true,
        historyConflict: false,
      ),
    ];
  }

  @override
  Future<void> dismissLinks(LinkBatch batch) async {
    dismissed.add(batch.id);
  }
}

class _Task extends Fake implements AssistantTask {
  _Task(
    this.id,
    this.phase, {
    this.generation = 1,
    this.request = '',
    this.deferredOrders = false,
  });
  @override
  final String request;
  @override
  final bool deferredOrders;
  @override
  final String id;
  @override
  final String phase;
  @override
  final int generation;
  @override
  int get done => 0;
  @override
  DateTime get updatedAt => DateTime(2026, 12, 12, 12, 10);
  @override
  List<AssistantAttachment> get files => [
    AssistantAttachment('/cache/$id.png'),
  ];
}

class _Hub extends ChangeNotifier implements TaskHub {
  @override
  bool autoSave = false;
  @override
  Future<void> refreshSettings() async {}
  @override
  bool enabled = false;
  @override
  bool monitor = false;
  @override
  String? openedId;
  @override
  final pending = <AssistantTask>[];
  @override
  final links = <LinkBatch>[];
  @override
  Future<void> refreshLinks() async {}
  @override
  Future<void> refresh() async {}

  final removed = <String>[];
  final stoppedIds = <String>[];
  final starts = <VoidCallback>[];
  final ends = <(String, bool, bool)>[];
  bool allowed = true;
  @override
  bool get notificationsRequested => enabled;
  @override
  bool notificationsBlocked = false;
  int openedSettings = 0;
  @override
  Future<bool> openNotificationSettings() async {
    openedSettings++;
    return true;
  }

  int configured = 0;

  void open(String id) {
    openedId = id;
    notifyListeners();
  }

  @override
  void consumeOpen() => openedId = null;
  @override
  bool isRunning(String id) =>
      pending.any((e) => e.id == id && e.phase == 'reading');
  @override
  void stop(String id) => stoppedIds.add(id);
  @override
  Future<void> remove(AssistantTask task) async {
    pending.remove(task);
    removed.add(task.id);
    notifyListeners();
  }

  @override
  Future<bool> configure({required bool enabled, required bool monitor}) async {
    configured++;
    notificationsBlocked = enabled && !allowed;
    if (notificationsBlocked) {
      notifyListeners();
      return false;
    }
    this.enabled = enabled;
    this.monitor = monitor;
    notifyListeners();
    return true;
  }

  @override
  Future<String> startChat(VoidCallback stop) async {
    starts.add(stop);
    return 'chat-${starts.length}';
  }

  @override
  Future<void> endChat(
    String id, {
    required bool stopped,
    required bool failed,
  }) async {
    ends.add((id, stopped, failed));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Chat extends DeepSeekAdapter {
  final requests = <Completer<String>>[];
  @override
  Future<DeepSeekAccount> account() async =>
      const DeepSeekAccount(connectionId: 'chat');
  @override
  Future<String> chat({
    required String connectionId,
    required List<Map<String, String>> messages,
    required bool consented,
    Future<void>? cancelSignal,
  }) {
    final reply = Completer<String>();
    requests.add(reply);
    return reply.future;
  }
}

void main() {
  late _Hub hub;
  late _Chat adapter;
  setUp(() {
    hub = _Hub();
    adapter = _Chat();
  });
  tearDown(() {
    adapter.dispose();
    hub.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    double scale = 1,
    bool duplicates = false,
    AssistantJournal? journal,
  }) async {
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
          journal: journal,
          adapter: adapter,
          tasks: hub,
          pickFiles: () async => [
            const AssistantAttachment('/cache/order.png'),
            if (duplicates) const AssistantAttachment('/other/order.png'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text).first;
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('多批发票可展开逐项核对，通知定位到具体批次，长待办不遮挡新答复', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 648);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (var i = 1; i <= 6; i++) {
      hub.links.add(
        LinkBatch('test', 'batch-$i', [
          Invoice(id: i, sellerName: '销售方$i', totalAmount: 10.01),
        ]),
      );
    }
    hub.pending.add(_Task('review', 'waiting'));
    await open(tester, scale: 1.85);
    expect(find.text('6 批 · ¥60.06'), findsOneWidget);
    for (final label in ['添加订单或发票', '写一段催票消息', '本月未关联订单', '查看任务']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('查看任务'));
    await tester.pumpAndSettle();
    expect(find.text('待关联发票 · 6 张').hitTestable(), findsOneWidget);
    await tap(tester, '待关联发票 · 6 张');
    expect(find.text('#6 销售方6'), findsOneWidget);
    expect(find.text('1 张发票'), findsNWidgets(6));
    expect(find.text('¥10.01'), findsNWidgets(6));
    await tap(tester, '待关联发票 · 6 张');
    hub.open('batch-4');
    await tester.pumpAndSettle();
    expect(find.text('#4 销售方4').hitTestable(), findsOneWidget);
    await tap(tester, '待关联发票 · 6 张');
    hub.open('batch-4');
    await tester.pumpAndSettle();
    expect(find.text('#4 销售方4').hitTestable(), findsOneWidget);
    final input = find.byKey(const ValueKey('assistant_input'));
    await tester.enterText(input, '打开第二笔');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('本机查询').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本次先核对与明确指令优先，查重和查账均不展示自动保存', (tester) async {
    hub.autoSave = true;
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('识别并自动保存清晰单据'), findsOneWidget);
    await tap(tester, '本次先核对');
    expect(find.byTooltip('识别并预览附件'), findsOneWidget);
    final input = find.byKey(const ValueKey('assistant_input'));
    for (final text in ['只查重', '本月未关联订单', '先看看']) {
      await tester.enterText(input, text);
      await tester.pumpAndSettle();
      expect(find.text('自动保存'), findsNothing);
      expect(find.byTooltip('识别并自动保存清晰单据'), findsNothing);
    }
    await tester.enterText(input, '');
    await tester.pumpAndSettle();
    expect(find.byTooltip('识别并预览附件'), findsOneWidget);
    expect(hub.autoSave, isTrue);
    await tester.tap(find.byTooltip('移除order.png'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('识别并自动保存清晰单据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('待关联批次按发票区分，返回不静默丢失所选关联，移除必须再次核实', (tester) async {
    final journal = _ReviewJournal();
    hub.links.add(
      LinkBatch('test', 'invoice-7', [
        const Invoice(id: 7, sellerName: '示例销售方', totalAmount: 10),
      ]),
    );
    await open(tester, journal: journal);
    expect(find.text('#7 示例销售方'), findsOneWidget);
    await tap(tester, '核对关联 · 1 张发票 · ¥10.00');
    await tester.tap(find.byType(HyperCheck));
    await tester.pumpAndSettle();
    expect(find.text('移除此批提醒'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('放弃已选关联？'), findsOneWidget);
    await tap(tester, '继续核对');
    expect(find.text('确认关联 1 张发票'), findsOneWidget);
    await tester.tap(find.byType(HyperCheck));
    await tester.pumpAndSettle();
    await tap(tester, '移除此批提醒');
    await tap(tester, '继续核对');
    expect(journal.dismissed, isEmpty);
    await tap(tester, '移除此批提醒');
    await tap(tester, '移除提醒');
    expect(journal.dismissed, ['invoice-7']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅存票后的订单余件可单独核对，不能误报发票', (tester) async {
    hub.pending.add(
      _Task('order', 'waiting', request: '只保存发票', deferredOrders: true),
    );
    await open(tester, scale: 1.9);
    expect(find.text('待核对订单'), findsOneWidget);
    expect(find.text('核对订单'), findsOneWidget);
    expect(find.text('待核对发票'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('矮横屏有待办时，先展示上传和提问，点查看任务直达待办', (tester) async {
    hub.pending.add(_Task('batch', 'waiting'));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.reset);
    await open(tester, scale: 1.85);
    for (final label in ['添加订单或发票', '写一段催票消息', '本月未关联订单', '查看任务']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(find.text(label)).dy, lessThan(236));
    }
    await tester.tap(find.text('查看任务'));
    await tester.pumpAndSettle();
    expect(find.text('待核对').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('只读任务显示结果而非保存提醒，保留快捷操作，新增附件紧邻输入框', (tester) async {
    hub.pending.addAll([
      _Task('duplicates', 'waiting', request: '只查重'),
      _Task('preview', 'waiting', request: '先看一下'),
    ]);
    await open(tester);
    expect(find.text('查重完成'), findsOneWidget);
    expect(find.text('查看结果'), findsOneWidget);
    expect(find.text('继续核对'), findsNothing);
    expect(find.text('添加订单或发票'), findsOneWidget);
    hub.open('preview');
    await tester.pumpAndSettle();
    expect(find.text('预览就绪'), findsOneWidget);
    expect(find.text('查看预览'), findsOneWidget);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('order.png')).dy,
      greaterThan(tester.getBottomLeft(find.text('查看预览')).dy),
    );
    expect(find.text('进度通知'), findsOneWidget);
    expect(find.byTooltip('进度通知设置'), findsNothing);
    expect(adapter.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同名附件按原序号分别移除，去重后的单项显示原名', (tester) async {
    await open(tester, duplicates: true);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.text('附件 1 · order.png'), findsOneWidget);
    expect(find.text('附件 2 · order.png'), findsOneWidget);
    await tester.tap(find.byTooltip('移除附件 1 · order.png'));
    await tester.pumpAndSettle();
    expect(find.text('order.png'), findsOneWidget);
    expect(find.byTooltip('移除order.png'), findsOneWidget);
  });

  testWidgets('通知仅定位对应批次，移除需确认且过期确认不能删除恢复后的批次', (tester) async {
    hub.pending.addAll([_Task('first', 'waiting'), _Task('second', 'stopped')]);
    await open(tester);
    expect(find.text('first.png'), findsOneWidget);
    hub.open('second');
    await tester.pumpAndSettle();
    expect(hub.openedId, isNull);
    expect(find.text('second.png'), findsOneWidget);
    expect(find.text('恢复处理'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    await tap(tester, '移除');
    await tap(tester, '取消');
    expect(hub.removed, isEmpty);
    await tap(tester, '移除');
    hub.pending[1] = _Task('second', 'waiting', generation: 2);
    await tap(tester, '确认移除');
    expect(hub.removed, isEmpty);
    await tap(tester, '移除');
    await tap(tester, '确认移除');
    expect(hub.removed, ['second']);
    expect(find.text('first.png'), findsOneWidget);
  });

  testWidgets('紧凑屏运行进度可见，停止不删除或自动重试', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    hub.pending.add(_Task('long-task-name-for-reading', 'reading'));
    await open(tester, scale: 2);
    expect(find.textContaining('0/1'), findsOneWidget);
    await tap(tester, '停止');
    expect(hub.stoppedIds, ['long-task-name-for-reading']);
    expect(hub.removed, isEmpty);
    expect(adapter.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('附件通知默认关闭，系统拒绝后仍可核对，关总开关同步结束持续关注', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    await tap(tester, '进度通知');
    expect(hub.configured, 0);
    hub.allowed = false;
    await tap(tester, '允许进度通知');
    expect(hub.enabled, isFalse);
    expect(find.textContaining('系统未允许通知'), findsOneWidget);
    await tap(tester, '前往通知设置');
    expect(hub.openedSettings, 1);
    expect(hub.configured, 1);
    expect(hub.enabled, isFalse);
    hub.allowed = true;
    await tap(tester, '允许进度通知');
    expect(find.text('前往通知设置'), findsNothing);
    await tap(tester, '在等待核对时持续关注');
    expect(hub.enabled, isTrue);
    expect(hub.monitor, isTrue);
    await tap(tester, '允许进度通知');
    expect(hub.enabled, isFalse);
    expect(hub.monitor, isFalse);
    await tap(tester, '完成');
    expect(find.text('order.png'), findsOneWidget);
    expect(adapter.requests, isEmpty);
  });

  testWidgets('聊天等待中可关闭通知，不中断对话或丢弃输入文字', (tester) async {
    hub.enabled = true;
    await open(tester);
    final input = find.byKey(const ValueKey('assistant_input'));
    await tester.enterText(input, '帮我起草催票短信');
    await tester.pump();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(hub.starts, isEmpty);
    await tap(tester, '仅发送本条');
    expect(hub.starts, hasLength(1));
    await tester.tap(find.byTooltip('进度通知设置'));
    await tester.pumpAndSettle();
    await tap(tester, '允许进度通知');
    await tap(tester, '完成');
    expect(hub.enabled, isFalse);
    expect(hub.ends, isEmpty);
    await tester.tap(find.byTooltip('停止等待'));
    await tester.pumpAndSettle();
    adapter.requests.single.complete('延迟回复');
    await tester.pumpAndSettle();
    expect(hub.ends, [('chat-1', true, false)]);
    expect(tester.widget<TextField>(input).controller!.text, '帮我起草催票短信');
  });

  test('通知仅对应已授权的聊天，已停止请求的迟到回调不能停止下一轮', () async {
    final session = AssistantSession(adapter, tasks: hub);
    addTearDown(session.dispose);
    await session.refresh();
    Future<bool> send(String id) =>
        session.send(approvedConnection: id, text: '问题', includeContext: false);
    expect(await send('stale'), isFalse);
    expect(hub.starts, isEmpty);
    final first = send('chat');
    hub.starts.single();
    await Future<void>.delayed(Duration.zero);
    expect(hub.ends, [('chat-1', true, false)]);
    final second = send('chat');
    hub.starts.first();
    expect(session.pending, '问题');
    adapter.requests[1].complete('有效回复');
    expect(await second, isTrue);
    adapter.requests[0].complete('旧回复');
    expect(await first, isFalse);
    final third = send('chat');
    adapter.requests[2].completeError(const DeepSeekException('连接中断'));
    expect(await third, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(hub.ends, [
      ('chat-1', true, false),
      ('chat-2', false, false),
      ('chat-3', false, true),
    ]);
    expect(session.turns.single.answer, '有效回复');
  });
}
