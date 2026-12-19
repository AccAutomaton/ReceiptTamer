import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/screens/settings/settings_screen.dart';

import 'harness/ledger_golden_harness.dart';

void main() {
  setUpAll(loadLedgerGoldenFonts);
  for (final variant in LedgerGoldenVariants.representative) {
    testWidgets('设置分组和模型入口 ${variant.fileStem}', (tester) async {
      addTearDown(tester.resetLedgerGoldenView);
      PackageInfo.setMockInitialValues(
        appName: 'ReceiptTamer',
        packageName: 'com.acautomaton.receipt.tamer',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
        installerStore: null,
      );
      await tester.pumpLedgerGolden(
        variant: variant,
        child: ProviderScope(
          child: Builder(
            builder: (context) => AppTypography.applyUiTextSize(
              context: context,
              child: const SettingsScreen(),
            ),
          ),
        ),
      );
      await tester.settleLedgerGolden();
      expect(tester.takeException(), isNull);
      expect(find.text('模型管理'), findsOneWidget);
      expect(find.text('模型供应商'), findsOneWidget);
      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile('baselines/settings-${variant.fileStem}.png'),
      );
      await tester.scrollUntilVisible(find.text('View On GitHub'), 220);
      await tester.pumpAndSettle();
      expect(find.text('View On GitHub').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
