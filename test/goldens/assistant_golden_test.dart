import '../support/chat_fakes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/main_shell.dart';

import 'harness/ledger_golden_harness.dart';

class _Offline extends DeepSeekAdapter {
  @override
  Future<DeepSeekAccount> account() async => const DeepSeekAccount();
}

void main() {
  setUpAll(loadLedgerGoldenFonts);
  for (final variant in LedgerGoldenVariants.representative) {
    testWidgets('助手与居中导航 ${variant.fileStem}', (tester) async {
      final adapter = _Offline();
      addTearDown(adapter.dispose);
      addTearDown(tester.resetLedgerGoldenView);
      await tester.pumpLedgerGolden(
        variant: variant,
        child: Builder(
          builder: (context) => AppTypography.applyUiTextSize(
            context: context,
            child: MainShellLayout(
              selectedIndex: MainDestination.assistant.index,
              onDestinationSelected: (_) {},
              child: AssistantScreen(
                adapter: adapter,
                history: MemoryChat(),
                pickFiles: () async => const [
                  AssistantAttachment('/cache/2026年白玉兰街餐饮发票.pdf'),
                  AssistantAttachment('/cache/外卖订单_021903.png'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.settleLedgerGolden();
      if (variant == LedgerGoldenVariants.androidCompactLightLarge) {
        await tester.tap(find.byTooltip('添加图片或 PDF'));
        await tester.pumpAndSettle();
        expect(find.text('附件 · 2 份'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('assistant_input'))).dy,
        lessThan(tester.getTopLeft(find.byType(GlassNavigationBar)).dy),
      );
      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile('baselines/assistant-${variant.fileStem}.png'),
      );
    });
  }
}
