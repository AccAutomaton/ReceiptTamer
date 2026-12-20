import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/screens/assistant/chat_message.dart';

void main() {
  testWidgets('ChatKit 卡片和嵌套列表原生展示，窄屏大字保留工具详情和回滚入口', (tester) async {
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
    expect(find.text('回滚到此处'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('show_widget'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
