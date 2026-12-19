import 'dart:ui' show SemanticsAction;

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

void main() {
  testWidgets('金额粘贴只规范完整币值，无效格式和超精度金额保留原文且不能提交', (tester) async {
    final key = GlobalKey<FormState>();
    final price = TextEditingController();
    addTearDown(price.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Form(
            key: key,
            child: AppAmountField(controller: price, required: true),
          ),
        ),
      ),
    );
    final input = find.byType(EditableText);
    for (final entry in {
      '￥ 1，234.50 元': '1234.50',
      '¥2,000,300': '2000300',
      '.5': '.5',
      '0.01': '0.01',
      '32.': '32.',
    }.entries) {
      await tester.enterText(input, entry.key);
      expect(price.text, entry.value);
      expect(key.currentState!.validate(), isTrue);
    }
    for (final entry in {
      '1,23.00': '请输入有效金额',
      '12.39元/份': '请输入有效金额',
      '29.856': '金额最多保留两位小数',
      '1e4': '请输入有效金额',
      '9007199254740993.12': '金额过大，无法精确保存',
      '0.00': '金额须大于 0',
      '': '请输入金额',
    }.entries) {
      await tester.enterText(input, entry.key);
      expect(price.text, entry.key);
      expect(key.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text(entry.value), findsOneWidget);
    }
    await tester.enterText(input, '29.85');
    await tester.pump();
    expect(find.text('请输入金额'), findsNothing);
    expect(key.currentState!.validate(), isTrue);
  });

  testWidgets('读屏可独立选择日期，取消不填入日期，外部更新会读出新值', (tester) async {
    final date = TextEditingController();
    addTearDown(date.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              const AppAmountField(label: '实付金额', required: true),
              AppDateField(label: '日期', required: true, controller: date),
              const AppTextField(label: '订单号'),
            ],
          ),
        ),
      ),
    );
    final picker = find.bySemanticsLabel('日期，必填');
    final node = tester.getSemantics(picker);
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.value, '选择日期');
    expect(node.rect.height, greaterThanOrEqualTo(48));
    tester.semantics.tap(find.semantics.byLabel('日期，必填'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(date.text, isEmpty);
    date.text = '2026年7月12日 星期日';
    await tester.pumpAndSettle();
    expect(tester.getSemantics(picker).getSemanticsData().value, date.text);
  });

  testWidgets('AppTextField suffix IconButton uses plain field styling', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: AppTextField(
            controller: TextEditingController(),
            suffixIcon: HyperIconAction(
              icon: const HyperIcon(Icons.arrow_drop_down),
              onPressed: () {},
            ),
          ),
        ),
      ),
    );

    final iconContext = tester.element(find.byType(HyperIcon));
    final colorScheme = AppTheme.lightTheme.colorScheme;
    expect(IconTheme.of(iconContext).color, colorScheme.onSurfaceVariant);
    expect(
      tester.widget<HyperIconAction>(find.byType(HyperIconAction)).tone,
      HyperToolTone.plain,
    );
  });

  testWidgets('AppTextField uses an opaque flat field without blur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: AppTextField(hint: '字段提示')),
      ),
    );

    final field = tester.widget<MiuixTextField>(find.byType(MiuixTextField));
    expect(field.colors!.backgroundColor, AppEntityTokens.lightSubtleFill);
    expect(field.colors!.backgroundColor.a, 1);
    expect(field.cornerRadius, AppRadii.control);
    expect(field.useLabelAsPlaceholder, isTrue);
    expect(field.colors!.borderColor, AppTheme.lightTheme.colorScheme.primary);
    await tester.enterText(find.byType(MiuixTextField), '确认单据');
    await tester.pumpAndSettle();
    expect(find.text('字段提示'), findsNothing);
    expect(find.text('确认单据'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
