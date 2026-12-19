import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

void main() {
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
