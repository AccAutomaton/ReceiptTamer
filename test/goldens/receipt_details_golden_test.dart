import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_detail_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_detail_screen.dart';

import 'harness/ledger_golden_harness.dart';

void main() {
  setUpAll(loadLedgerGoldenFonts);
  for (final variant in LedgerGoldenVariants.representative) {
    for (final invoice in [true, false]) {
      final name = invoice ? 'invoice-detail' : 'order-detail';
      testWidgets('合开单据详情保留长号码、金额与关联入口 $name ${variant.fileStem}', (
        tester,
      ) async {
        addTearDown(tester.resetLedgerGoldenView);
        await tester.pumpLedgerGolden(
          variant: variant,
          child: ProviderScope(
            overrides: [
              orderRepositoryProvider.overrideWithValue(_Orders()),
              invoiceRepositoryProvider.overrideWithValue(_Invoices()),
            ],
            child: Builder(
              builder: (context) => AppTypography.applyUiTextSize(
                context: context,
                child: invoice
                    ? const InvoiceDetailScreen(invoiceId: 9)
                    : const OrderDetailScreen(orderId: 1),
              ),
            ),
          ),
        );
        await tester.settleLedgerGolden();
        expect(tester.takeException(), isNull);
        expect(
          find.text(
            invoice ? _invoice.invoiceNumber : _orders.first.orderNumber,
          ),
          findsOneWidget,
        );
        expect(find.byTooltip(invoice ? '复制发票号码' : '复制订单号'), findsOneWidget);
        await expectLater(
          find.byKey(ledgerGoldenBoundaryKey),
          matchesGoldenFile('baselines/$name-${variant.fileStem}.png'),
        );
        final repair = find.text(invoice ? '补充原件' : '补充截图');
        expect(repair.hitTestable(), findsOneWidget);
        await tester.tap(repair);
        await tester.pumpAndSettle();
        expect(find.text('从相册选择').hitTestable(), findsOneWidget);
        expect(find.text('选择 PDF'), invoice ? findsOneWidget : findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(repair.hitTestable(), findsOneWidget);
        final bottom = find.text(
          invoice ? _orders.last.shopName : _invoice.sellerName,
        );
        await tester.ensureVisible(bottom);
        await tester.pumpAndSettle();
        expect(bottom.hitTestable(), findsOneWidget);
        if (invoice) {
          final sum = find.text('实付合计');
          await tester.ensureVisible(sum);
          await tester.pumpAndSettle();
          expect(sum.hitTestable(), findsOneWidget);
          expect(find.textContaining('69.50'), findsOneWidget);
        }
        final manage = find.text(invoice ? '管理关联' : '更换发票');
        await tester.ensureVisible(manage);
        await tester.pumpAndSettle();
        expect(manage.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

const _orders = [
  Order(
    id: 1,
    shopName: '南风小馆',
    orderDate: '2026-07-08',
    mealTime: 'lunch',
    orderNumber: '12345678909876543210',
    amount: 37.5,
    createdAt: '2026-07-08T11:46:00',
  ),
  Order(
    id: 2,
    shopName: '南风小馆（滨江店）',
    orderDate: '2026-07-10',
    mealTime: 'dinner',
    orderNumber: '9876543210987654',
    amount: 32.0,
  ),
];
const _invoice = Invoice(
  id: 9,
  invoiceNumber: '26314400000123456789',
  invoiceDate: '2026-07-10',
  sellerName: '南风餐饮管理有限公司滨江分公司',
  totalAmount: 64.5,
);

class _Orders extends OrderRepository {
  @override
  Future<Order?> getById(int id) async => _orders.first;
  @override
  Future<List<Order>> getByIds(List<int> ids) async => _orders;
}

class _Invoices extends InvoiceRepository {
  @override
  Future<Invoice?> getById(int id) async => _invoice;
  @override
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) async => [1, 2];
  @override
  Future<List<Invoice>> getByOrderId(
    int orderId, {
    int? limit,
    int? offset,
  }) async => [_invoice];
}
