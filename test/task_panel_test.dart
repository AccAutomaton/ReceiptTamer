import 'support/chat_fakes.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';

class _Hub extends ChangeNotifier implements TaskHub {
  @override
  bool enabled = false;
  @override
  bool monitor = false;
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

void main() {
  late _Hub hub;
  late ChatModel adapter;
  setUp(() {
    hub = _Hub();
    adapter = ChatModel();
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
          history: MemoryChat(),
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

  testWidgets('附件通知默认关闭，系统拒绝后仍可核对，关总开关同步结束持续关注', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('进度通知设置'));
    await tester.pumpAndSettle();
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
    await tap(tester, '多份附件实时进度');
    expect(hub.enabled, isTrue);
    expect(hub.monitor, isTrue);
    await tap(tester, '允许进度通知');
    expect(hub.enabled, isFalse);
    expect(hub.monitor, isFalse);
    await tap(tester, '完成');
    expect(find.text('order.png'), findsOneWidget);
    expect(adapter.requests, isEmpty);
  });
}
