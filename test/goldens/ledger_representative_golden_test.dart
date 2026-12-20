import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/providers/home_overview_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart'
    show invoiceRepositoryProvider;
import 'package:receipt_tamer/presentation/providers/order_provider.dart'
    show orderRepositoryProvider;
import 'package:receipt_tamer/presentation/screens/home/home_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_month_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/liquid_glass_background.dart';
import 'package:receipt_tamer/presentation/widgets/main_shell.dart';

import 'fixtures/ledger_visual_fixtures.dart';
import 'harness/ledger_golden_harness.dart';

const _variants = <LedgerGoldenVariant>[
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.light,
    textScale: 1,
  ),
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.light,
    textScale: 1.3,
  ),
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.light,
    textScale: 2,
  ),
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.dark,
    textScale: 1,
  ),
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.dark,
    textScale: 1.3,
  ),
  LedgerGoldenVariant(
    id: 'android_regular',
    size: Size(412, 915),
    brightness: Brightness.dark,
    textScale: 2,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.light,
    textScale: 1,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.light,
    textScale: 1.3,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.light,
    textScale: 2,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.dark,
    textScale: 1,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.dark,
    textScale: 1.3,
  ),
  LedgerGoldenVariant(
    id: 'android_compact',
    size: Size(360, 800),
    brightness: Brightness.dark,
    textScale: 2,
  ),
];

void main() {
  setUpAll(loadLedgerGoldenFonts);

  for (final variant in _variants) {
    testWidgets('home ${variant.fileStem}', (tester) async {
      addTearDown(tester.resetLedgerGoldenView);
      await tester.pumpLedgerGolden(
        variant: variant,
        child: ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(
              LedgerFixtureOrderRepository(),
            ),
            invoiceRepositoryProvider.overrideWithValue(
              LedgerFixtureInvoiceRepository(),
            ),
          ],
          child: LiquidGlassBackground(child: const HomeScreen()),
        ),
      );
      await tester.settleLedgerGolden();

      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile('baselines/home-${variant.fileStem}.png'),
      );
    });
  }

  for (final variant in _variants.where(
    (v) => v.size.width == 412 && v.textScale == 1,
  )) {
    testWidgets('首页账行下穿底栏且末行可见 ${variant.fileStem}', (tester) async {
      addTearDown(tester.resetLedgerGoldenView);
      const safeArea = FakeViewPadding(top: 24, bottom: 24);
      tester.view.padding = safeArea;
      tester.view.viewPadding = safeArea;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      // Preserve the real soft shadow instead of painting a solid test outline.
      final previous = debugDisableShadows;
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = previous);
      await tester.pumpLedgerGolden(
        variant: variant,
        child: ProviderScope(
          overrides: [homeOverviewProvider.overrideWith((_) => _longFeed())],
          child: Builder(
            builder: (context) => AppTypography.applyUiTextSize(
              context: context,
              child: MainShellLayout(
                selectedIndex: MainDestination.home.index,
                onDestinationSelected: (_) {},
                child: const HomeScreen(),
              ),
            ),
          ),
        ),
      );
      await tester.settleLedgerGolden();

      final dock = tester.getRect(
        find.byKey(const ValueKey('glass_nav_island')),
      );
      final scroll = find.byKey(const ValueKey('home-scroll-view'));
      expect(tester.getRect(scroll).bottom, variant.size.height);
      expect(
        tester
            .widgetList<LedgerEntryRow>(find.byType(LedgerEntryRow))
            .any((row) => dock.overlaps(tester.getRect(find.byWidget(row)))),
        isTrue,
      );
      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile('baselines/home-feed-${variant.fileStem}.png'),
      );

      await tester.drag(scroll, Offset(0, -variant.size.height));
      await tester.pumpAndSettle();
      final last = find.byKey(const ValueKey('recent-order-10'));
      expect(last.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(last).bottom,
        lessThanOrEqualTo(
          dock.top - GlassNavigationBar.gap + precisionErrorTolerance,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }
}

HomeOverview _longFeed() {
  const stores = ['南风小馆', '青禾便当（滨江店）', '云栖食堂', '米香小厨', '南山面馆'];
  return HomeOverview(
    orderCount: 128,
    invoiceCount: 43,
    uninvoicedOrderCount: 26,
    uninvoicedShopCount: 9,
    recentOrders: [
      for (var i = 0; i < 10; i++)
        RecentOrderItem(
          id: i + 1,
          collectedAt: DateTime(2026, 7, 10 - i ~/ 2),
          orderDate: DateTime(2026, 7, 10 - i ~/ 2),
          title: stores[i % stores.length],
          amount: [36.00, 28.50, 42.80, 26.00, 19.90][i % stores.length],
          referenceNumber: 'RT-FIX-${32109 - i * 23}',
          hasInvoice: i % 3 != 1,
          mealTime: i.isEven ? 'dinner' : 'lunch',
        ),
    ],
  );
}
