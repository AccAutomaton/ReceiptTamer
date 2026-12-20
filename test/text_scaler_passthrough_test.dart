import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/order/month_fast_scroll_bar.dart';

void main() {
  testWidgets('compound required labels inherit the active UI text scaler', (
    tester,
  ) async {
    final activeScaler = AppTypography.enlargeUiText(
      const TextScaler.linear(1.5),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: activeScaler),
          child: Scaffold(
            body: ListView(
              children: [
                const AppTextField(label: '必填文本', required: true),
                AppSelectField<String>(
                  label: '必填选项',
                  required: true,
                  options: const ['选项'],
                  displayValue: (value) => value,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final compoundLabels = tester
        .widgetList<RichText>(find.byType(RichText))
        .where(
          (richText) =>
              const {'必填文本 *', '必填选项 *'}.contains(richText.text.toPlainText()),
        )
        .toList();

    expect(compoundLabels, hasLength(2));
    for (final label in compoundLabels) {
      expect(label.textScaler, same(activeScaler));
      expect(label.textScaler.scale(14), 22.5);
    }
  });

  testWidgets('拖动中的日期预览跟随运行时字号变化，在窄屏不溢出', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final normal = AppTypography.enlargeUiText(TextScaler.noScaling);
    final large = AppTypography.enlargeUiText(const TextScaler.linear(2));

    Widget app(TextScaler scaler) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(320, 220), textScaler: scaler),
        child: Scaffold(
          body: SizedBox(
            width: 320,
            height: 220,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ListView(
                  controller: controller,
                  children: const [SizedBox(height: 1500)],
                ),
                MonthFastScrollBar(
                  controller: controller,
                  months: [DateTime(2026, 1), DateTime(2025, 12)],
                  visibleIndex: 1,
                  visibleDay: 31,
                  onScrubbing: (_) {},
                  onJumpToIndex: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    RichText preview() => tester.widget<RichText>(
      find.descendant(
        of: find.text('2025年12月31日'),
        matching: find.byType(RichText),
      ),
    );

    await tester.pumpWidget(app(normal));
    controller.jumpTo(300);
    await tester.pumpAndSettle();
    final grip = find.byKey(MonthFastScrollBar.handleKey);
    final finger = await tester.startGesture(tester.getCenter(grip));
    await finger.moveBy(const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(preview().textScaler, same(normal));
    await tester.pumpWidget(app(large));
    await tester.pumpAndSettle();
    expect(preview().textScaler, same(large));
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
