import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_search_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

void main() {
  testWidgets('横屏键盘展开时，搜索、取消与输入框同屏可用且保留输入连接', (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final answer = showGlassSearchDialog(
      context: tester.element(find.byType(Scaffold)),
      title: '搜索订单',
      hint: '店铺或订单号',
    );
    await tester.pumpAndSettle();
    final editor = find.byType(EditableText);
    final state = tester.state<EditableTextState>(editor);
    await tester.enterText(editor, 'QA051');
    for (final height in [240.0, 0.0, 240.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(editor), same(state));
      expect(state.widget.focusNode.hasFocus, isTrue);
      expect(state.widget.controller.selection.baseOffset, 5);
      if (height > 0) {
        expect(find.bySemanticsLabel('取消').hitTestable(), findsOneWidget);
        expect(find.bySemanticsLabel('搜索').hitTestable(), findsOneWidget);
        expect(tester.getBottomRight(editor).dy, lessThan(80));
      }
    }
    await tester.tap(find.bySemanticsLabel('搜索'));
    await tester.pumpAndSettle();
    expect(await answer, 'QA051');
  });

  testWidgets('弹窗随输入法切换高度时保留当前编辑连接和光标', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showDialog<void>(
      context: tester.element(find.byType(Scaffold)),
      builder: (context) => GlassAlertDialog(
        title: const Text('搜索订单'),
        content: const TextField(autofocus: true),
        actions: [TextButton(onPressed: () {}, child: const Text('搜索'))],
      ),
    );
    await tester.pumpAndSettle();
    final editor = find.byType(EditableText);
    await tester.enterText(editor, 'QA051');
    final state = tester.state<EditableTextState>(editor);
    for (final height in [425.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(editor), same(state));
      expect(state.widget.focusNode.hasFocus, isTrue);
      expect(state.widget.controller.selection.baseOffset, 5);
      expect(find.text('QA051'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('bottom sheet keeps blur local and uses a high-opacity fill', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GlassBottomSheet(child: Text('新增订单'))),
      ),
    );

    final surface = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(GlassBottomSheet),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(surface.fillColor?.a, closeTo(0.94, 0.002));
    expect(surface.blurSigma, 10);
    expect(surface.preset, GlassSurfacePreset.sheet);
    expect(surface.boxShadow, isNull);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('dialog blurs only its own high-opacity surface', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlassAlertDialog(title: Text('删除订单'), content: Text('此操作不可撤销')),
        ),
      ),
    );

    final surface = tester.widget<GlassSurface>(
      find.descendant(
        of: find.byType(GlassAlertDialog),
        matching: find.byType(GlassSurface),
      ),
    );
    expect(surface.fillColor?.a, closeTo(0.94, 0.002));
    expect(surface.blurSigma, 12);
    expect(surface.preset, GlassSurfacePreset.dialog);
    expect(surface.boxShadow, isNull);

    final blur = find.byType(BackdropFilter);
    expect(blur, findsOneWidget);
    final blurSize = tester.getSize(blur);
    expect(blurSize.width, lessThan(412));
    expect(blurSize.height, lessThan(915));
  });
}
