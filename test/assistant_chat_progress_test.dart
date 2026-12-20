import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/chat_fakes.dart';

void main() {
  const progress = MethodChannel('com.acautomaton.receipt.tamer/progress');
  late TaskHub hub;
  late ChatModel adapter;
  final calls = <MethodCall>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hub = TaskHub();
    adapter = ChatModel();
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(progress, (call) async {
          calls.add(call);
          return call.method == 'permission' ? false : null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(progress, null);
    adapter.dispose();
    hub.dispose();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(
          adapter: adapter,
          history: MemoryChat(),
          tasks: hub,
          pickFiles: () async => const [
            AssistantAttachment('/cache/order.png'),
            AssistantAttachment('/other/order.png'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('同名附件按原序号分别移除，去重后的单项显示原名', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('进度通知设置'), findsNothing);
    expect(find.text('进度通知'), findsNothing);
    expect(calls, isEmpty);
    await tester.tap(find.text('附件 · 2 份'));
    await tester.pumpAndSettle();
    expect(find.text('附件 1 · order.png'), findsOneWidget);
    expect(find.text('附件 2 · order.png'), findsOneWidget);
    await tester.tap(find.byTooltip('移除附件 1 · order.png').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('order.png'), findsOneWidget);
    await tester.tap(find.byTooltip('移除order.png').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('清空附件'), findsNothing);
    expect(find.byTooltip('移除order.png'), findsNothing);
  });

  testWidgets('进页面和起草不弹权限，仅首次发送申请一次，拒绝后两次对话均完成', (tester) async {
    await open(tester);
    expect(find.byTooltip('进度通知设置'), findsNothing);
    final input = find.byKey(const ValueKey('assistant_input'));
    for (final text in ['午餐', '晚餐']) {
      await tester.enterText(input, text);
      await tester.pumpAndSettle();
      if (text == '午餐') expect(calls, isEmpty);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(
        calls.where(
          (call) =>
              call.method == 'permission' && call.arguments['request'] == true,
        ),
        hasLength(1),
      );
      expect(calls.where((call) => call.method == 'publish'), isEmpty);
    }
    expect(adapter.requests, hasLength(2));
    expect(find.text('晚餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
