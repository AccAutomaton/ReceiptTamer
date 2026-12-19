import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

void main() {
  testWidgets('读屏激活短模型菜单时每一项都能单独聚焦，选择只提交一次', (tester) async {
    final changes = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: AppSelectField<String>(
            label: '模型',
            value: '默认模型',
            options: const ['默认模型', '手动输入模型 ID'],
            displayValue: (v) => v,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    final selected = tester
        .getSemantics(find.bySemanticsLabel('模型'))
        .getSemanticsData();
    expect(selected.value, '默认模型');
    expect(selected.flagsCollection.isButton, isTrue);
    tester.semantics.tap(find.semantics.byLabel('模型'));
    await tester.pumpAndSettle();
    final option = find.semantics.byLabel('手动输入模型 ID');
    expect(option, findsOneWidget);
    expect(
      option.evaluate().single.getSemanticsData().flagsCollection.isButton,
      isTrue,
    );
    tester.semantics.tap(option);
    await tester.pumpAndSettle();
    expect(changes, ['手动输入模型 ID']);
    expect(find.semantics.byLabel('手动输入模型 ID'), findsNothing);
  });

  testWidgets('AppSelectField uses a filled surface without blur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: AppSelectField<String>(
                value: 'breakfast',
                options: const ['breakfast', 'lunch'],
                displayValue: (value) => value,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    final surface = tester.widget<MiuixSurface>(find.byType(MiuixSurface));
    expect(surface.color, AppEntityTokens.lightSubtleFill);
    expect(surface.color!.a, 1);
    expect(surface.shadowElevation, 0);
    expect(surface.cornerRadius, AppRadii.control);
    expect(surface.border, isNull);
    expect(find.text('breakfast'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('AppSelectField offers choices and dispatches one selection', (
    tester,
  ) async {
    final changes = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: AppSelectField<String>(
                value: 'breakfast',
                options: const ['breakfast', 'lunch'],
                displayValue: (value) => value,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(MiuixGlassDropdownPreference));
    await tester.pumpAndSettle();
    expect(find.text('lunch'), findsOneWidget);
    await tester.tap(find.text('lunch'));
    await tester.pumpAndSettle();
    expect(changes, ['lunch']);
    expect(find.text('lunch'), findsNothing);
  });
  testWidgets('长模型 ID 可完整辨认并从底部菜单选择', (tester) async {
    const longId = 'custom-endpoint/receipt-automation-plus-2026-12';
    final changes = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: AppSelectField<String>(
              label: '模型',
              value: '本地',
              options: const ['本地', longId],
              displayValue: (v) => v,
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('本地'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(longId)).maxLines, isNull);
    await tester.tap(find.text(longId));
    await tester.pumpAndSettle();
    expect(changes, [longId]);
  });
}
