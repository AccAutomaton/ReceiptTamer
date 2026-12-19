import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/presentation/screens/export/export_options_screen.dart';

void main() {
  testWidgets('整行切换导出格式，大字可滚到最后一个选项，按钮始终可见', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ExportOptionsScreen(invoiceIds: [1], orderIds: [1]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final choice = find.text('用餐证明');
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isFalse);
    expect(find.text('PDF'), findsNWidgets(2));
    expect(find.text('XLSX'), findsOneWidget);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    final button = find.text('开始导出');
    final buttonTop = tester.getTopLeft(button);
    await tester.fling(find.byType(ListView), const Offset(0, -560), 1600);
    await tester.pumpAndSettle();
    final last = find.text('明细表跳过无用餐记录的日期');
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(last).dy, lessThan(buttonTop.dy));
    expect(tester.getTopLeft(button), buttonTop);
    expect(tester.takeException(), isNull);
  });
  testWidgets('custom export toggles expose checked semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ExportOptionsScreen(invoiceIds: [1], orderIds: [1]),
        ),
      ),
    );
    await tester.pump();

    final mealRemark = find.bySemanticsLabel('添加用餐证明备注');
    final invoiceTime = find.bySemanticsLabel('在发票上标注订单时间');
    final invoiceRemark = find.bySemanticsLabel('添加发票备注');

    expect(mealRemark, findsOneWidget);
    expect(invoiceTime, findsOneWidget);
    expect(invoiceRemark, findsOneWidget);
    expect(
      tester.getSemantics(mealRemark),
      matchesSemantics(
        label: '添加用餐证明备注',
        isButton: true,
        hasTapAction: true,
        hasCheckedState: true,
        isChecked: false,
      ),
    );
    expect(
      tester.getSemantics(invoiceTime),
      matchesSemantics(
        label: '在发票上标注订单时间',
        isButton: true,
        hasTapAction: true,
        hasCheckedState: true,
        isChecked: false,
      ),
    );

    await tester.tap(invoiceTime);
    await tester.pump();

    expect(
      tester.getSemantics(find.bySemanticsLabel('在发票上标注订单时间')),
      matchesSemantics(
        label: '在发票上标注订单时间',
        isButton: true,
        hasTapAction: true,
        hasCheckedState: true,
        isChecked: true,
      ),
    );
    semantics.dispose();
  });
}
