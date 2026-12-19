import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';

void main() {
  testWidgets('紧凑空态保留恢复操作，不给非新增操作默认加号', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmptyState(
            icon: Icons.search_off,
            isCompact: true,
            title: '无匹配结果',
            actionLabel: '清除筛选',
            onAction: () => calls++,
          ),
        ),
      ),
    );
    expect(
      find.byWidgetPredicate((w) => w is HyperIcon && w.icon == Icons.add),
      findsNothing,
    );
    await tester.tap(find.text('清除筛选'));
    expect(calls, 1);
  });

  testWidgets('EmptyState action can omit an unrelated leading icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmptyState(
            icon: Icons.error_outline,
            title: '加载失败',
            actionLabel: '重试',
            actionIcon: null,
            onAction: () {},
          ),
        ),
      ),
    );

    expect(find.widgetWithText(HyperAction, '重试'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is HyperIcon && w.icon == Icons.add),
      findsNothing,
    );
    expect(find.byType(HyperAction), findsOneWidget);
  });
}
