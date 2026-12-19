import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

void main() {
  test('light theme keeps action colors while flattening every control', () {
    final theme = AppTheme.lightTheme;
    final colorScheme = theme.colorScheme;

    expect(colorScheme.primary, AppPalette.actionPrimary);
    expect(colorScheme.secondary, AppPalette.actionSecondary);
    expect(colorScheme.tertiary, AppPalette.warningMuted);
    expect(colorScheme.shadow, Colors.transparent);

    final filledBackground = theme.filledButtonTheme.style?.backgroundColor
        ?.resolve(<WidgetState>{});
    expect(filledBackground, AppPalette.actionPrimary);

    final outlinedSide = theme.outlinedButtonTheme.style?.side?.resolve(
      <WidgetState>{},
    );
    expect(
      outlinedSide?.color,
      AppPalette.actionOutline.withValues(alpha: 0.72),
    );
    expect(outlinedSide?.width, 1);

    expect(theme.cardTheme.elevation, 0);
    expect(theme.cardTheme.shadowColor, Colors.transparent);
    expect(theme.cardTheme.shape, isA<RoundedRectangleBorder>());
    expect(
      theme.cardTheme.shape,
      isNot(isA<AppReliefRoundedRectangleBorder>()),
    );

    final buttonStyles = [
      theme.elevatedButtonTheme.style!,
      theme.filledButtonTheme.style!,
      theme.outlinedButtonTheme.style!,
      theme.textButtonTheme.style!,
    ];
    const states = <Set<WidgetState>>[
      <WidgetState>{},
      <WidgetState>{WidgetState.hovered},
      <WidgetState>{WidgetState.focused},
      <WidgetState>{WidgetState.pressed},
      <WidgetState>{WidgetState.disabled},
    ];
    for (final style in buttonStyles) {
      final idleShape = style.shape?.resolve(const <WidgetState>{});
      expect(idleShape, isA<RoundedRectangleBorder>());
      expect(idleShape, isNot(isA<AppReliefRoundedRectangleBorder>()));
      for (final state in states) {
        expect(style.elevation?.resolve(state), 0);
        expect(style.shadowColor?.resolve(state), Colors.transparent);
        expect(style.shape?.resolve(state), idleShape);
      }
    }

    expect(AppEntityTokens.lightShadow, isEmpty);
    expect(AppEntityTokens.lightControlShadow, isEmpty);
    expect(AppEntityTokens.lightHighlight, Colors.transparent);
    expect(AppEntityTokens.lightRidge, Colors.transparent);

    final inputTheme = theme.inputDecorationTheme;
    expect(inputTheme.enabledBorder, isA<OutlineInputBorder>());
    expect(inputTheme.enabledBorder, isNot(isA<AppReliefInputBorder>()));
    expect(
      (inputTheme.enabledBorder! as OutlineInputBorder).borderSide,
      BorderSide.none,
    );
    expect(
      (inputTheme.focusedBorder! as OutlineInputBorder).borderSide,
      BorderSide(color: colorScheme.primary),
    );

    final fabTheme = theme.floatingActionButtonTheme;
    expect(fabTheme.elevation, 0);
    expect(fabTheme.focusElevation, 0);
    expect(fabTheme.hoverElevation, 0);
    expect(fabTheme.highlightElevation, 0);
    expect(fabTheme.disabledElevation, 0);

    final datePickerTheme = theme.datePickerTheme;
    expect(datePickerTheme.elevation, 0);
    expect(datePickerTheme.shadowColor, Colors.transparent);
    expect(datePickerTheme.rangePickerElevation, 0);
    expect(datePickerTheme.rangePickerShadowColor, Colors.transparent);
  });

  test('light and dark themes share the zero-elevation surface contract', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      expect(theme.colorScheme.shadow, Colors.transparent);
      expect(theme.cardTheme.elevation, 0);
      expect(theme.cardTheme.shadowColor, Colors.transparent);
      expect(theme.dialogTheme.elevation, 0);
      expect(theme.bottomSheetTheme.elevation, 0);
      expect(theme.bottomSheetTheme.modalElevation, 0);
      expect(theme.snackBarTheme.elevation, 0);
      expect(theme.navigationBarTheme.elevation, 0);

      for (final style in [
        theme.elevatedButtonTheme.style!,
        theme.filledButtonTheme.style!,
        theme.outlinedButtonTheme.style!,
        theme.textButtonTheme.style!,
      ]) {
        for (final state in WidgetState.values) {
          expect(style.elevation?.resolve({state}), 0);
          expect(style.shadowColor?.resolve({state}), Colors.transparent);
        }
      }
    }

    expect(AppEntityTokens.darkShadow, isEmpty);
    expect(AppEntityTokens.darkControlShadow, isEmpty);
    expect(AppEntityTokens.darkHighlight, Colors.transparent);
    expect(AppEntityTokens.darkRidge, Colors.transparent);
    expect(AppShadows.glass, isNotEmpty);
  });

  testWidgets('custom app controls default to visible enabled action colors', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              AppButton(
                text: 'secondary',
                type: AppButtonType.secondary,
                onPressed: () {},
              ),
              AppIconButton(icon: Icons.search, onPressed: () {}),
              GlassNavigationBar(
                selectedIndex: MainDestination.assistant.index,
                onDestinationSelected: (_) {},
              ),
            ],
          ),
        ),
      ),
    );

    final secondary = tester.widget<MiuixButton>(
      find.widgetWithText(MiuixButton, 'secondary'),
    );
    expect(secondary.colors!.color, AppEntityTokens.lightSubtleFill);
    expect(
      secondary.colors!.contentColor,
      AppTheme.lightTheme.colorScheme.primary,
    );
    final button = find.descendant(
      of: find.byType(AppIconButton),
      matching: find.byType(MiuixIconButton),
    );
    final surface =
        tester.widget<MiuixIconButton>(button).child as DecoratedBox;
    expect((surface.decoration as ShapeDecoration).color, Colors.transparent);
    final icon = find.descendant(of: button, matching: find.byType(HyperIcon));
    expect(IconTheme.of(tester.element(icon)).color, AppPalette.ink);

    final assistant = find.byKey(const ValueKey('glass_nav_assistant'));
    await tester.pumpAndSettle();
    final nav = find.byType(MiuixGlassNavigationBar);
    final control = tester.widget<MiuixGlassNavigationBar>(nav);
    expect(control.shadow, isNull);
    expect(control.selectedIndex, MainDestination.assistant.index);
    final indicator = find.descendant(
      of: nav,
      matching: find.byType(AnimatedContainer),
    );
    expect(indicator, findsOneWidget);
    expect(find.byType(AssistantSymbol), findsOneWidget);
    expect(tester.getCenter(indicator), tester.getCenter(assistant));
    expect(
      find.descendant(of: assistant, matching: find.byType(GlassSurface)),
      findsNothing,
    );
  });
}
