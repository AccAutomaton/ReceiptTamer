import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_conversation.dart';

class _Chat extends DeepSeekAdapter {
  ModelProviderConfig provider = const ModelProviderConfig();
  String? connection = 'first';
  final requests = <List<Map<String, String>>>[];
  Future<String> Function() answer = () async => '请先核对配送费。';
  Future<void>? stopped;

  @override
  Future<DeepSeekAccount> account() async =>
      DeepSeekAccount(connectionId: connection, provider: provider);

  @override
  Future<String> chat({
    required String connectionId,
    required List<Map<String, String>> messages,
    required bool consented,
    Future<void>? cancelSignal,
  }) {
    expect(consented, isTrue);
    expect(connectionId, connection);
    requests.add(messages);
    stopped = cancelSignal;
    return answer();
  }
}

void main() {
  late _Chat chat;
  setUp(() => chat = _Chat());
  tearDown(() => chat.dispose());
  final input = find.byKey(const ValueKey('assistant_input'));

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: AssistantScreen(
              adapter: chat,
              pickFiles: () async => const [
                AssistantAttachment('/cache/private.pdf'),
                AssistantAttachment('/cache/order.PNG'),
                AssistantAttachment('/cache/private.pdf'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('连接按钮在普通和紧凑布局中各提供一个完整的读屏名称', (tester) async {
    chat.connection = null;
    for (final scale in [1.0, 1.4]) {
      await open(tester, scale: scale);
      final action = find.bySemanticsLabel('模型供应商');
      expect(action, findsOneWidget);
      expect(tester.getSemantics(action).tooltip, isEmpty);
    }
  });

  Future<void> send(WidgetTester tester, String message) async {
    await tester.enterText(input, message);
    await tester.pump();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('发给 ${chat.provider.label}？'), findsOneWidget);
    expect(
      find.textContaining('${chat.provider.endpoint}/chat/completions'),
      findsOneWidget,
    );
    expect(find.textContaining('模型 ${chat.provider.model}'), findsOneWidget);
  }

  testWidgets('欢迎页快捷提问保留原草稿，重复点按不追加也不自动发送', (tester) async {
    await open(tester);
    await tester.enterText(input, '午餐');
    final choice = find.text('本月未关联订单');
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.text('午餐\n本月未关联的有哪些'), findsOneWidget);
    expect(chat.requests, isEmpty);
  });

  testWidgets('文件处理动作跟随指令，查账追问保留附件且不启动识别', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    for (final (message, action) in [
      ('只看', '只识别不保存'),
      ('先不存', '只识别不保存'),
      ('不要入库', '只识别不保存'),
      ('只检查重复', '仅检查重复'),
      ('只查重', '仅检查重复'),
      ('仅存票', '识别并预览附件'),
      ('关联订单', '识别并预览附件'),
      ('还有多少未关联订单', '发送文字'),
      ('本月未关联订单', '发送文字'),
      ('只看第一家', '发送文字'),
      ('「保存」的订单', '发送文字'),
      ('第一张关联订单', '发送文字'),
    ]) {
      await tester.enterText(input, message);
      await tester.pump();
      expect(
        find.byTooltip(action).hitTestable(),
        findsOneWidget,
        reason: message,
      );
    }
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('本机查询'), findsOneWidget);
    expect(find.text('private.pdf'), findsOneWidget);
    expect(find.text('order.PNG'), findsOneWidget);
    expect(chat.requests, isEmpty);
  });

  testWidgets('未配置时先确认再离开，取消后保留草稿和文件且可继续本机查账', (tester) async {
    chat.connection = null;
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '帮我写一段催票消息');
    await tester.pump();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('设置模型供应商'), findsOneWidget);
    expect(find.textContaining('尚未发送'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('帮我写一段催票消息'), findsOneWidget);
    expect(find.text('private.pdf'), findsOneWidget);
    await tester.enterText(input, '打开第二笔');
    await tester.pump();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('本机查询'), findsOneWidget);
    expect(find.text('设置模型供应商'), findsNothing);
    expect(chat.requests, isEmpty);
  });

  testWidgets('模型表格窄屏可横向查看，保留完整原文和回退，不加载外部资源', (tester) async {
    const answer =
        '**核对凭证**\n\n| 单据 | 金额 | 备注 |\n|---|---:|---|\n| 实付 | 45.90 | 包含配送费 |\n\n'
        '![附件示例](https://example.org/tracking.jpg)\n\n'
        '[订单详情](file:///private/doc.pdf)\n\n> 以实际开票为准。';
    var rewind = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 288,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.85)),
                child: AssistantExchange(
                  turn: const AssistantTurn('如何核对', answer, modelLabel: '示例模型'),
                  onBefore: () {},
                  onAfter: () => rewind++,
                  onReceipt: () {},
                  onFollow: (_) {},
                  onOpen: (_) => fail('不能打开模型链接'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(tester.getSize(find.byType(Table)).width, greaterThan(288));
    expect(find.byType(Image), findsNothing);
    expect(find.text('45.90', findRichText: true), findsWidgets);
    expect(find.text(answer), findsNothing);
    expect(find.byTooltip('复制回复原文'), findsOneWidget);
    await tester.tap(find.byTooltip('查看回复原文'));
    await tester.pumpAndSettle();
    expect(find.text(answer), findsOneWidget);
    await tester.ensureVisible(find.text('保留到这里'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留到这里'));
    await tester.pumpAndSettle();
    expect(rewind, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('拒绝和失败均保留草稿，逐次授权范围区分本条和最近对话', (tester) async {
    await open(tester);
    await send(tester, '实付和开票金额不同');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(chat.requests, isEmpty);
    expect(find.text('实付和开票金额不同'), findsOneWidget);
    chat.answer = () => Future.error(const DeepSeekException('请检查网络'));
    await send(tester, '请检查差额');
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(find.text('请检查网络'), findsOneWidget);
    expect(find.text('请检查差额'), findsOneWidget);
    chat.answer = () async => '核对配送费';
    await send(tester, '怎么核对？');
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(find.text('核对配送费'), findsOneWidget);
    expect(chat.requests.last, hasLength(2));
    await send(tester, '还有呢？');
    await tester.tap(find.text('同时发送最近 1 轮对话'));
    await tester.pumpAndSettle();
    expect(chat.requests.last.skip(1).map((m) => m['content']), [
      '怎么核对？',
      '核对配送费',
      '还有呢？',
    ]);
    await send(tester, '单独发送');
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(chat.requests.last, hasLength(2));
    expect(chat.requests.last.last['content'], '单独发送');
  });

  testWidgets('附件停留本机，不能把 PDF 当订单，发送后仍可逐份移除', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.text('本机附件 · 2 份'), findsOneWidget);
    await tester.tap(find.text('private.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('添加订单'), findsNothing);
    expect(find.text('添加发票'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chat.requests, isEmpty);
    await send(tester, '如何整理单据？');
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(chat.requests.single.toString(), isNot(contains('/cache/')));
    expect(chat.requests.single.toString(), isNot(contains('private.pdf')));
    expect(find.text('private.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('移除private.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('private.pdf'), findsNothing);
    expect(find.text('order.PNG'), findsOneWidget);
    await tester.tap(find.text('order.PNG'));
    await tester.pumpAndSettle();
    expect(find.text('添加订单'), findsOneWidget);
    expect(find.text('添加发票'), findsOneWidget);
  });

  testWidgets('本机追问无需密钥，原始问题与结果不会附带在普通聊天里', (tester) async {
    await open(tester);
    await tester.enterText(input, '打开第二笔');
    await tester.pump();
    await tester.tap(find.byTooltip('发送文字'));
    await tester.pumpAndSettle();
    expect(find.text('本机查询'), findsOneWidget);
    expect(chat.requests, isEmpty);
    await send(tester, '发票怎么整理？');
    expect(find.textContaining('同时发送最近'), findsNothing);
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(chat.requests.single, hasLength(2));
    expect(chat.requests.single.toString(), isNot(contains('第二笔')));
  });

  testWidgets('连接切换使确认窗口失效，不能向新账户发送旧授权文字', (tester) async {
    await open(tester);
    await send(tester, '草稿不丢失');
    chat.connection = 'other';
    chat.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(chat.requests, isEmpty);
    expect(find.text('草稿不丢失'), findsOneWidget);
    expect(find.text('连接已更改，请重新确认发送。'), findsOneWidget);
  });

  testWidgets('自定义供应商显示完整地址和实际模型，换模型清空上下文并作废旧确认', (tester) async {
    chat.provider = const ModelProviderConfig(
      isDeepSeek: false,
      endpoint: 'https://example.org/openai/v1',
      model: 'lab-1',
    );
    await open(tester);
    expect(find.text('模型供应商'), findsOneWidget);
    await send(tester, '旧问题');
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(find.text('example.org · lab-1'), findsOneWidget);
    await send(tester, '新问题');
    // A stale snapshot must be rejected even if a provider implementation
    // incorrectly reuses an opaque connection ID after changing models.
    chat.provider = const ModelProviderConfig(
      isDeepSeek: false,
      endpoint: 'https://example.org/openai/v1',
      model: 'lab-2',
    );
    chat.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('同时发送最近 1 轮对话'));
    await tester.pumpAndSettle();
    expect(chat.requests, hasLength(1));
    expect(find.text('连接已更改，请重新确认发送。'), findsOneWidget);
    await send(tester, '再问一次');
    expect(find.textContaining('同时发送最近'), findsNothing);
    await tester.tap(find.text('仅发送本条'));
    await tester.pumpAndSettle();
    expect(chat.requests.last, hasLength(2));
    expect(chat.requests.last.toString(), isNot(contains('旧问题')));
  });

  test('停止后迟到的回复不覆盖下一轮，切换连接时清空已发送的上下文', () async {
    final session = AssistantSession(chat);
    addTearDown(session.dispose);
    await session.refresh();
    Future<bool> sendText(String text) => session.send(
      approvedConnection: session.connectionId!,
      text: text,
      includeContext: true,
    );
    final pending = Completer<String>();
    chat.answer = () => pending.future;
    final abandoned = sendText('旧问题');
    expect(await sendText('重复提交'), isFalse);
    expect(chat.requests, hasLength(1));
    session.stop();
    await chat.stopped;
    chat.answer = () async => '新回复';
    expect(await sendText('新问题'), isTrue);
    pending.complete('旧回复');
    expect(await abandoned, isFalse);
    expect(session.turns.single.answer, '新回复');
    chat.connection = null;
    await session.refresh();
    expect(session.turns, isEmpty);
    expect(session.connectionId, isNull);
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
    expect(find.byTooltip('发送文字').hitTestable(), findsOneWidget);
  });

  for (final keyboard in [false, true]) {
    testWidgets('超过一屏的回复从开头阅读，末条回复不提供无效回退，键盘 $keyboard', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final response = List.generate(42, (i) => '第$i行核对结果').join('\n');
      chat.answer = () async => response;
      await open(tester);
      await send(tester, '请逐行列出');
      if (keyboard) {
        addTearDown(tester.view.resetViewInsets);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      }
      await tester.tap(find.text('仅发送本条'));
      await tester.pumpAndSettle();
      if (keyboard) {
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
      }
      final top = tester.getTopLeft(find.text(response)).dy;
      expect(top, greaterThan(tester.getBottomLeft(find.byTooltip('操作历史')).dy));
      expect(top, lessThan(230));
      expect(
        tester
            .widget<AssistantExchange>(find.byType(AssistantExchange))
            .onAfter,
        isNull,
      );
    });
  }

  testWidgets('短横屏的三个快捷入口都能点，切换键盘和旋转不吞换行或草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await open(tester, scale: 1.85);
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
      for (final label in ['添加订单或发票', '写一段催票消息', '本月未关联订单']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(find.text(label)).dy,
          lessThan(size.height - 84),
        );
      }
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
    expect(find.byTooltip('发送文字').hitTestable(), findsOneWidget);
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, first);
    expect(tester.takeException(), isNull);
    expect(chat.requests, isEmpty);
  });
}
