import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_month_sheet.dart';

void main() {
  testWidgets('运行中更改系统字号时，静态标题和正文一起放大并恢复', (tester) async {
    var factor = 1.0;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTypography.preserveOriginalSize(child: const Text('标题')),
        const Text('正文'),
      ],
    );
    Future<List<double>> measure(double value) async {
      factor = value;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(
              textScaler: _LiveSystemScaler(value, () => factor),
            ),
            child: Builder(
              builder: (context) => AppTypography.applyUiTextSize(
                context: context,
                child: content,
              ),
            ),
          ),
        ),
      );
      return [
        tester.getSize(find.text('标题')).height,
        tester.getSize(find.text('正文')).height,
      ];
    }

    final normal = await measure(1);
    final enlarged = await measure(1.8);
    expect(enlarged[0], greaterThan(normal[0]));
    expect(enlarged[1], greaterThan(normal[1]));
    expect(await measure(1), normal);
  });

  test('Tinos 四种字形在 Flutter 字体清单中保持注册', () {
    final pubspec = File(
      'pubspec.yaml',
    ).readAsStringSync().replaceAll('\r\n', '\n');

    expect(pubspec, contains('- family: Tinos'));
    for (final asset in [
      'assets/fonts/Tinos-Regular.ttf',
      'assets/fonts/Tinos-Italic.ttf',
      'assets/fonts/Tinos-Bold.ttf',
      'assets/fonts/Tinos-BoldItalic.ttf',
    ]) {
      expect(pubspec, contains('- asset: $asset'));
    }
    expect(
      pubspec,
      contains(
        'Tinos-Italic.ttf\n          weight: 400\n          style: italic',
      ),
    );
    expect(
      pubspec,
      contains(
        'Tinos-BoldItalic.ttf\n          weight: 700\n          style: italic',
      ),
    );
  });

  test('应用和 Material 浅暗主题统一标题、正文、金额与中文回退', () {
    for (final theme in [
      for (final brightness in Brightness.values)
        AppTypography.textTheme(brightness),
      AppTheme.lightTheme.textTheme,
      AppTheme.darkTheme.textTheme,
    ]) {
      for (final style in _styles(theme).take(8)) {
        expect(style.fontFamily, 'MiSans');
      }
      for (final style in _styles(theme).skip(8)) {
        expect(style.fontFamily, 'NotoSansSC');
      }
      expect(theme.headlineMedium!.fontSize, 32);
      expect(theme.displayLarge!.letterSpacing, greaterThan(-1));
      expect(theme.labelSmall!.letterSpacing, greaterThan(0));
      expect(theme.headlineMedium!.fontFamilyFallback, contains('NotoSansSC'));
    }
  });

  testWidgets('金额与工具文字保留等宽数字', (tester) async {
    late TextStyle amountStyle;
    late TextStyle utilityStyle;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            amountStyle = AppTypography.amount(context);
            utilityStyle = AppTypography.utility(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(amountStyle.fontFamily, 'MiSans');
    expect(utilityStyle.fontFamily, 'NotoSansSC');
    for (final style in [amountStyle, utilityStyle]) {
      expect(style.fontFamilyFallback, AppTypography.fontFallback);
      expect(style.fontFeatures, AppTypography.tabularFigures);
    }
  });

  testWidgets('真实 HyperBar 在大一号正文下保留标题原字号与限幅', (tester) async {
    late double enlargedBodySize;
    late double originalTitleSize;
    late double reportedAccessibilityScale;
    late double clampedAccessibilityScale;

    for (final platformScale in [1.3, 2.0]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) {
            final mediaQuery = MediaQuery.of(context);
            return MediaQuery(
              data: mediaQuery.copyWith(
                textScaler: TextScaler.linear(platformScale),
              ),
              child: Builder(
                builder: (context) => AppTypography.applyUiTextSize(
                  context: context,
                  child: child!,
                ),
              ),
            );
          },
          home: Scaffold(
            appBar: HyperBar(
              title: AppTypography.preserveOriginalSize(
                child: Builder(
                  builder: (context) {
                    originalTitleSize = MediaQuery.textScalerOf(
                      context,
                    ).scale(26);
                    clampedAccessibilityScale =
                        AppTypography.accessibilityScaleOf(context);
                    return const Text('页面标题');
                  },
                ),
              ),
            ),
            body: Builder(
              builder: (context) {
                enlargedBodySize = MediaQuery.textScalerOf(context).scale(14);
                reportedAccessibilityScale = AppTypography.accessibilityScaleOf(
                  context,
                );
                return const Text('正文');
              },
            ),
          ),
        ),
      );

      expect(enlargedBodySize, closeTo(15 * platformScale, 0.001));
      expect(
        originalTitleSize,
        closeTo(26 * platformScale.clamp(0, 1.34), 0.001),
      );
      expect(reportedAccessibilityScale, closeTo(platformScale, 0.001));
      expect(clampedAccessibilityScale, closeTo(platformScale, 0.001));
    }
  });

  test('重复组合字号增量不会二次放大', () {
    final enlarged = AppTypography.enlargeUiText(TextScaler.noScaling);

    expect(enlarged.scale(14), 15);
    expect(enlarged.scale(16), 16.5);
    expect(enlarged.scale(20), 20);
    expect(identical(AppTypography.enlargeUiText(enlarged), enlarged), isTrue);
  });

  testWidgets('默认大一号不会把月份栏高度比例误判为两倍', (tester) async {
    late double headerExtent;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => AppTypography.applyUiTextSize(
            context: context,
            child: Builder(
              builder: (context) {
                headerExtent = ledgerMonthHeaderExtent(
                  context,
                  sheetWidth: 380,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    expect(headerExtent - 2 * ledgerMonthFadeSafeTop, inInclusiveRange(48, 64));
  });
}

List<TextStyle> _styles(TextTheme theme) => [
  theme.displayLarge!,
  theme.displayMedium!,
  theme.displaySmall!,
  theme.headlineLarge!,
  theme.headlineMedium!,
  theme.headlineSmall!,
  theme.titleLarge!,
  theme.titleMedium!,
  theme.titleSmall!,
  theme.bodyLarge!,
  theme.bodyMedium!,
  theme.bodySmall!,
  theme.labelLarge!,
  theme.labelMedium!,
  theme.labelSmall!,
];

// SystemTextScaler 保留当次设置的比例，但 scale() 通过引擎读取实时字号。
final class _LiveSystemScaler extends TextScaler {
  const _LiveSystemScaler(this.textScaleFactor, this._current);

  @override
  final double textScaleFactor;
  final double Function() _current;

  @override
  double scale(double fontSize) => fontSize * _current();
}
