import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/screens/export/export_options_screen.dart';

void main() {
  testWidgets('横屏 1.85 倍字号的首末开关可操作，导出按钮独立可见', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 320);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = 1.85;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ExportOptionsScreen(invoiceIds: [1], orderIds: [1, 2]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.text('开始导出');
    final proof = find.text('用餐证明');
    expect(button.hitTestable(), findsOneWidget);
    expect(
      tester.getTopRight(button).dx,
      lessThan(tester.getTopLeft(proof).dx),
    );
    await tester.tap(proof);
    await tester.pumpAndSettle();
    expect(
      tester.widget<HyperCheck>(find.byType(HyperCheck).first).value,
      isFalse,
    );
    final last = find.text('空白日期');
    await tester.dragUntilVisible(
      last,
      find.byType(ListView),
      const Offset(0, -110),
    );
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    expect(button.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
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
    expect(
      tester.widget<HyperCheck>(find.byType(HyperCheck).first).value,
      isFalse,
    );
    expect(find.text('PDF'), findsNWidgets(2));
    expect(find.text('XLSX'), findsOneWidget);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(
      tester.widget<HyperCheck>(find.byType(HyperCheck).first).value,
      isTrue,
    );
    final button = find.text('开始导出');
    final buttonTop = tester.getTopLeft(button);
    await tester.fling(find.byType(ListView), const Offset(0, -560), 1600);
    await tester.pumpAndSettle();
    final last = find.text('空白日期');
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(last).dy, lessThan(buttonTop.dy));
    expect(tester.getTopLeft(button), buttonTop);
    expect(tester.takeException(), isNull);
  });
  testWidgets('两种 PDF 的备注独立，取消和返回保留原文，清除只作用于当前项', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ExportOptionsScreen(invoiceIds: [1], orderIds: [1]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    for (final type in ['发票', '用餐证明']) {
      await tap('添加$type备注');
      await tester.enterText(find.byType(TextField), '  $type 原文  ');
      await tap('确定');
      expect(find.text('$type 原文'), findsOneWidget);

      await tap('$type 原文');
      await tester.enterText(find.byType(TextField), '尚未确认');
      await tap('取消');
      expect(find.text('$type 原文'), findsOneWidget);

      await tap('$type 原文');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('$type 原文'), findsOneWidget);
    }
    await tap('发票 原文');
    await tap('清除');
    expect(find.text('添加发票备注'), findsOneWidget);
    expect(find.text('发票 原文'), findsNothing);
    expect(find.text('用餐证明 原文'), findsOneWidget);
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
