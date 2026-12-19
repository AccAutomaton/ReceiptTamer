import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/uninvoiced_shop_summary.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/presentation/providers/invoice_assistant_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/home/home_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoice_assistant/invoice_assistant_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_edit_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

void main() {
  testWidgets('跨店改选需确认，收起原店仍可核对并从清单查看详情', (tester) async {
    final container = ProviderContainer.test(
      overrides: [orderRepositoryProvider.overrideWithValue(_ShopOrders())],
    );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const InvoiceAssistantScreen()),
        GoRoute(
          path: '/orders/:id',
          builder: (_, state) =>
              Scaffold(body: Text('查看订单 ${state.pathParameters['id']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('甲店');
    await tap('全选');
    await tap('乙店');
    await tap('全选');
    expect(find.text('切换店铺？'), findsOneWidget);
    await tap('保留原选择');
    expect(container.read(invoiceAssistantProvider).selectedOrderIds, {1, 2});
    await tap('合计 ¥31.50');
    await tap('原单002');
    expect(find.text('查看订单 2'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(container.read(invoiceAssistantProvider).selectedOrderIds, {1, 2});
    await tap('全选');
    await tap('切换店铺');
    expect(container.read(invoiceAssistantProvider).selectedOrderIds, {3});
    await tester.tap(find.byTooltip('清空选择'));
    await tester.pumpAndSettle();
    expect(container.read(invoiceAssistantProvider).hasSelection, isFalse);
  });

  testWidgets('home quick access opens the shop-based invoice assistant', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
        GoRoute(
          path: '/invoice-assistant',
          builder: (_, _) => const InvoiceAssistantScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(_FakeOrderRepository()),
          invoiceRepositoryProvider.overrideWithValue(_FakeInvoiceRepository()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await tester.pumpAndSettle();

    final shortcut = find.byKey(
      const ValueKey('home-invoice-assistant-action'),
    );
    await tester.ensureVisible(shortcut);
    expect(
      find.descendant(of: shortcut, matching: find.text('待关联订单')),
      findsOneWidget,
    );
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byType(InvoiceAssistantScreen), findsOneWidget);
    expect(find.text('待关联发票订单'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets(
    'invoice editor accepts multiple initial orders without field prefill',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            invoiceRepositoryProvider.overrideWithValue(
              _FakeInvoiceRepository(),
            ),
          ],
          child: const MaterialApp(
            home: InvoiceEditScreen(initialOrderIds: [1, 2]),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();

      expect(find.text('已选 2 笔'), findsOneWidget);

      final amountField = tester.widget<AppAmountField>(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppAmountField &&
              widget.label == AppConstants.labelTotalAmount,
        ),
      );
      expect(amountField.controller!.text, isEmpty);

      final sellerField = tester.widget<AppTextField>(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppTextField &&
              widget.label == AppConstants.labelSellerName,
        ),
      );
      expect(sellerField.controller!.text, isEmpty);
    },
  );
}

class _FakeOrderRepository extends OrderRepository {
  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async => const [];

  @override
  Future<int> getCount() async => 0;

  @override
  Future<List<Order>> getRecentlyCreated({int limit = 10}) async => const [];

  @override
  Future<Map<int, int>> getInvoiceCountsForOrders(List<int> orderIds) async =>
      const {};

  @override
  Future<List<UninvoicedShopSummary>> getUninvoicedShopSummaries({
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    return const [];
  }
}

class _FakeInvoiceRepository extends InvoiceRepository {
  @override
  Future<List<Invoice>> getAll({int? limit, int? offset}) async => const [];

  @override
  Future<int> getCount() async => 0;

  @override
  Future<List<Invoice>> getRecentlyCreated({int limit = 10}) async => const [];

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async =>
      const {};

  @override
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() async =>
      const [];
}

class _ShopOrders extends _FakeOrderRepository {
  @override
  Future<List<UninvoicedShopSummary>> getUninvoicedShopSummaries({
    DateTime? startDate,
    DateTime? endDate,
  }) async => const [
    UninvoicedShopSummary(
      shopKey: 'a',
      displayName: '甲店',
      orderCount: 2,
      totalAmount: 31.5,
    ),
    UninvoicedShopSummary(
      shopKey: 'b',
      displayName: '乙店',
      orderCount: 1,
      totalAmount: 14,
    ),
  ];

  @override
  Future<List<Order>> getUninvoicedOrdersForShop(
    String shopKey, {
    DateTime? startDate,
    DateTime? endDate,
  }) async => shopKey == 'a'
      ? const [
          Order(id: 1, amount: 20.5, orderNumber: '原单001'),
          Order(id: 2, amount: 11, orderNumber: '原单002'),
        ]
      : const [Order(id: 3, amount: 14, orderNumber: '新单003')];
}
