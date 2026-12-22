import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'support/chat_fakes.dart';

void main() {
  testWidgets('仅写账消息能查看单据和回滚，回滚后保留先前的单行查询记录', (tester) async {
    final model = ChatModel();
    addTearDown(model.dispose);
    final history = MemoryChat();
    await history.append('user', '今天的发票');
    await history.append('tool', '查询发票', {
      'tool': 'invoices_search',
      'args': <String, dynamic>{},
      'result': <String, dynamic>{'total_cents': 3520},
    });
    history.rows.add(
      ChatEntry(3, DateTime.now(), 'tool', '已修改发票 #1', {
        'tool': 'edit_record',
        'args': <String, dynamic>{},
        'result': <String, dynamic>{'kind': 'invoice', 'id': 1},
      }, 'write-1'),
    );
    await history.append('assistant', '已修改');
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: AssistantScreen(history: history, adapter: model),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('查询发票'), findsOneWidget);
    expect(find.text('合计 ¥35.20'), findsNothing);
    expect(find.text('查看单据'), findsOneWidget);
    await tester.tap(find.text('已修改发票 #1'));
    await tester.pumpAndSettle();
    expect(find.text('详情'), findsNothing);
    expect(find.textContaining('edit_record'), findsNothing);
    for (final button in ['取消', '确认回滚']) {
      expect(history.rows, hasLength(4));
      expect(find.text('回滚到此处'), findsOneWidget);
      await tester.tap(find.text('回滚到此处'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
    expect(history.rows.map((e) => e.kind), ['user', 'tool']);
    expect(find.text('查询发票'), findsOneWidget);
    expect(history.rows.last.data['result']['total_cents'], 3520);
    expect(find.text('今天的发票'), findsOneWidget);
    expect(find.text('回滚到此处'), findsNothing);
    expect(model.requests, isEmpty);
  });
  testWidgets('还原后草稿及迟到的文件选择结果不能进入新账本', (tester) async {
    final selected = Completer<List<AssistantAttachment>>();
    final model = ChatModel();
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(
          adapter: model,
          history: MemoryChat(),
          pickFiles: () => selected.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('assistant_input'));
    await tester.enterText(input, '旧草稿');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    LedgerCoordinator.didRestore();
    selected.complete(const [AssistantAttachment('/old.png')]);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('old.png'), findsNothing);
  });
}
