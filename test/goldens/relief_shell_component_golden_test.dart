import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/screens/orders/orders_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoices_screen.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_month_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/main_shell.dart';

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
    brightness: Brightness.dark,
    textScale: 1,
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
    brightness: Brightness.dark,
    textScale: 1,
  ),
];

void main() {
  setUpAll(loadLedgerGoldenFonts);

  for (final variant in _variants) {
    for (final invoices in [false, true]) {
      final name = invoices ? 'invoice-shell' : 'relief-shell';
      testWidgets('$name ${variant.fileStem}', (tester) async {
        addTearDown(tester.resetLedgerGoldenView);
        await tester.pumpLedgerGolden(
          variant: variant,
          child: ProviderScope(
            overrides: [
              orderRepositoryProvider.overrideWithValue(_Orders()),
              invoiceRepositoryProvider.overrideWithValue(_Invoices()),
            ],
            child: MainShellLayout(
              selectedIndex: invoices
                  ? MainDestination.invoices.index
                  : MainDestination.orders.index,
              onDestinationSelected: (_) {},
              child: invoices ? const InvoicesScreen() : const OrdersScreen(),
            ),
          ),
        );
        await tester.settleLedgerGolden();

        expect(tester.takeException(), isNull);
        expect(find.byType(HyperTool), findsNWidgets(2));
        expect(
          find.byType(LedgerMonthSheetSliver, skipOffstage: false),
          findsNWidgets(2),
        );
        expect(find.byType(LedgerEntryRow), findsWidgets);
        expect(find.byKey(const ValueKey('glass_nav_island')), findsOneWidget);

        final assistant = find.byKey(const ValueKey('glass_nav_assistant'));
        expect(
          tester.getCenter(assistant).dx,
          closeTo(variant.size.width / 2, 0.5),
        );
        expect(
          tester.getSize(assistant).shortestSide,
          greaterThanOrEqualTo(48),
        );

        await expectLater(
          find.byKey(ledgerGoldenBoundaryKey),
          matchesGoldenFile('baselines/$name-${variant.fileStem}.png'),
        );
      });
    }
  }
}

const _names = ['南风小馆', '青禾餐厅', '云栖食堂', '米香小厨', '半山面馆'];

class _Orders extends OrderRepository {
  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async => [
    for (var i = 0; i < 12; i++)
      Order(
        id: i + 1,
        shopName: _names[i % 5],
        orderNumber: '2026070915120600010$i',
        orderDate: i < 5 ? '2026-07-0${9 - i}' : '2026-06-${29 - i}',
        amount: [36.0, 28.5, 42.0, 26.0, 19.8][i % 5],
        mealTime: ['lunch', 'dinner', 'breakfast'][i % 3],
        hasInvoice: i % 3 != 1,
      ),
  ];
}

class _Invoices extends InvoiceRepository {
  @override
  Future<List<Invoice>> getAll({int? limit, int? offset}) async => [
    for (var i = 0; i < 12; i++)
      Invoice(
        id: i + 1,
        sellerName: '${_names[i % 5]}餐饮管理有限公司',
        invoiceNumber: '2026070915120600010$i',
        invoiceDate: i < 5 ? '2026-07-0${9 - i}' : '2026-06-${29 - i}',
        totalAmount: [36.0, 28.5, 42.0, 26.0, 19.8][i % 5],
      ),
  ];
  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> ids) async => {
    for (final id in ids) id: id % 3,
  };
}
