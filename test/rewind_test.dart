import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'support/chat_fakes.dart';

void main() {
  testWidgets('写入卡片右侧单独确认回滚，取消不改账，回滚后保留此前查询', (tester) async {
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
        'result': <String, dynamic>{
          'kind': 'invoice',
          'id': 1,
          'changes': {
            'total_amount': [35.2, 30.1],
          },
        },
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
    expect(find.text('查看单据'), findsNothing);
    expect(find.text('已修改发票 #1'), findsOneWidget);
    expect(find.text('价税合计　¥35.20 → ¥30.10'), findsOneWidget);
    final card = find.ancestor(
      of: find.text('已修改发票 #1'),
      matching: find.byType(AppCard),
    );
    final undo = find.byTooltip('回滚到此处');
    expect(
      tester.getTopLeft(undo).dx,
      greaterThanOrEqualTo(tester.getTopRight(card).dx),
    );
    expect(find.textContaining('edit_record'), findsNothing);
    for (final button in ['取消', '确认回滚']) {
      expect(history.rows, hasLength(4));
      expect(find.text('回滚到此处'), findsNothing);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(find.text('回滚到此处？'), findsOneWidget);
      expect(history.rows, hasLength(4));
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
    expect(history.rows.map((e) => e.kind), ['user', 'tool']);
    expect(find.text('查询发票'), findsOneWidget);
    expect(history.rows.last.data['result']['total_cents'], 3520);
    expect(find.text('今天的发票'), findsOneWidget);
    expect(undo, findsNothing);
    expect(model.requests, isEmpty);
  });
  testWidgets('已回滚的请求保留原文和简短状态，仍然有效的写入卡片可以继续回滚', (tester) async {
    final model = ChatModel();
    addTearDown(model.dispose);
    final now = DateTime.now();
    final history = MemoryChat([
      ChatEntry(1, now, 'user', '录入两笔订单', {'rewound': true}),
      ChatEntry(2, now, 'tool', '已新增订单', {
        'tool': 'add_order',
        'result': {'id': 1, 'kind': 'order', 'name': '南街店'},
      }, 'write-1'),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(history: history, adapter: model),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('有操作已回滚'), findsOneWidget);
    expect(find.text('录入两笔订单'), findsOneWidget);
    expect(find.text('南街店'), findsOneWidget);
    expect(find.byTooltip('回滚到此处'), findsOneWidget);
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
