import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/daily_meal_details.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/meal_proof_item.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/invoice_proration_util.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';

void main() {
  const breakfast = Order(
    id: 1,
    amount: 30,
    orderDate: '2026-07-01',
    mealTime: 'breakfast',
  );
  const lunch = Order(
    id: 2,
    amount: 70,
    orderDate: '2026-07-02',
    mealTime: 'lunch',
  );
  const dinner = Order(
    id: 3,
    amount: 25,
    orderDate: '2026-07-02',
    mealTime: 'dinner',
  );
  const firstInvoice = Invoice(id: 11, totalAmount: 80);
  const secondInvoice = Invoice(id: 12, totalAmount: 25);
  const equalTotalInvoice = Invoice(id: 13, totalAmount: 100);
  const ordersById = <int, Order>{1: breakfast, 2: lunch, 3: dinner};

  test(
    'one invoice prorates across many orders without changing its total',
    () {
      final result = InvoiceProrationUtil.calculate(
        invoice: firstInvoice,
        orders: const [breakfast, lunch],
      );

      expect(result.needsProration, isTrue);
      expect(result.orderAmounts[0].proratedInvoiceAmount, closeTo(24, 1e-9));
      expect(result.orderAmounts[1].proratedInvoiceAmount, closeTo(56, 1e-9));
      expect(
        result.orderAmounts.fold<double>(
          0,
          (sum, item) => sum + item.proratedInvoiceAmount,
        ),
        closeTo(firstInvoice.totalAmount, 1e-9),
      );
    },
  );

  test('cent remainders use the same order IDs regardless of export order', () {
    const rows = [
      Order(id: 3, amount: 1),
      Order(id: 2, amount: 1),
      Order(id: 1, amount: 1),
    ];
    for (final orders in [rows, rows.reversed.toList()]) {
      for (final (total, expected) in [
        (2.99, {1: 1.0, 2: 1.0, 3: .99}),
        (1.0, {1: .34, 2: .33, 3: .33}),
        (.01, {1: .01, 2: .0, 3: .0}),
        (3.01, {1: 1.01, 2: 1.0, 3: 1.0}),
      ]) {
        final result = InvoiceProrationUtil.calculate(
          invoice: Invoice(id: 2, totalAmount: total),
          orders: orders,
        );
        expect(result.orderAmounts.map((row) => row.order), orders);
        expect({
          for (final row in result.orderAmounts)
            row.order.id: row.proratedInvoiceAmount,
        }, expected);
      }
    }
  });

  test(
    'fractional cents go to the biggest remainder even for large totals',
    () {
      for (final (amount, total, expected) in [
        (1.0, 1.00, [.33, .67]),
        (40000000.0, 99999999.98, [33333333.33, 66666666.65]),
      ]) {
        final result = InvoiceProrationUtil.calculate(
          invoice: Invoice(totalAmount: total),
          orders: [
            Order(id: 1, amount: amount),
            Order(id: 2, amount: 2 * amount),
          ],
        );
        expect(
          result.orderAmounts.map((row) => row.proratedInvoiceAmount),
          expected,
        );
      }
    },
  );

  test(
    'a partial proof and daily details share the full invoice cent split',
    () async {
      const invoice = Invoice(id: 22, totalAmount: 43.20);
      const rows = {
        1: Order(
          id: 1,
          amount: 23.4,
          orderDate: '2026-12-16',
          mealTime: 'lunch',
        ),
        2: Order(
          id: 2,
          amount: 22.5,
          orderDate: '2026-12-18',
          mealTime: 'dinner',
        ),
      };
      final partial =
          await MealProofExportService.prepareMealProofItemsFromOrders(
            orders: [rows[2]!],
            getInvoiceIdsForOrder: (_) async => [22],
            getInvoiceById: (_) async => invoice,
            getOrderIdsForInvoice: (_) async => [2, 1],
            getOrderById: (id) async => rows[id],
          );
      final details = await MealDetailsExportService.prepareDailyMealDetails(
        invoices: const [invoice],
        getOrderIdsForInvoice: (_) async => [1, 2],
        getOrderById: (id) async => rows[id],
      );
      expect(partial.single.invoiceAmountDisplay, '21.18/43.20元');
      expect(details.first.lunchInvoice, 22.02);
      expect(details.last.dinnerInvoice, partial.single.proratedInvoiceAmount);
    },
  );

  test('a positive invoice without a paid base cannot be allocated', () {
    expect(
      () => InvoiceProrationUtil.calculate(
        invoice: firstInvoice,
        orders: const [Order(id: 1, amount: 0), Order(id: 2, amount: 0)],
      ),
      throwsA(isA<InvalidProrationException>()),
    );
  });

  test('one order continues to show only the invoice total', () async {
    final result = InvoiceProrationUtil.calculate(
      invoice: secondInvoice,
      orders: const [dinner],
    );
    final items = await MealProofExportService.prepareMealProofItems(
      invoices: const [secondInvoice],
      getOrderIdsForInvoice: (_) async => const [3],
      getOrderById: (orderId) async => ordersById[orderId],
    );

    expect(result.needsProration, isFalse);
    expect(result.orderAmounts.single.isProrated, isFalse);
    expect(items.single.invoiceAmountDisplay, '25.00元');
  });

  test('many orders show allocation even when their total matches invoice', () {
    final result = InvoiceProrationUtil.calculate(
      invoice: equalTotalInvoice,
      orders: const [breakfast, lunch],
    );

    expect(result.needsProration, isTrue);
    expect(result.orderAmounts.every((item) => item.isProrated), isTrue);
    expect(result.orderAmounts[0].proratedInvoiceAmount, 30);
    expect(result.orderAmounts[1].proratedInvoiceAmount, 70);
  });

  test(
    'meal proof prints allocated amount over total for equal totals',
    () async {
      final items = await MealProofExportService.prepareMealProofItems(
        invoices: const [equalTotalInvoice],
        getOrderIdsForInvoice: (_) async => const [1, 2],
        getOrderById: (orderId) async => ordersById[orderId],
      );

      expect(items.map((item) => item.invoiceAmountDisplay), [
        '30.00/100.00元',
        '70.00/100.00元',
      ]);
    },
  );

  test(
    'meal details count every order once and preserve invoice totals',
    () async {
      final details = await MealDetailsExportService.prepareDailyMealDetails(
        invoices: const [firstInvoice, secondInvoice],
        getOrderIdsForInvoice: (invoiceId) async => switch (invoiceId) {
          11 => const [1, 2],
          12 => const [3],
          _ => const [],
        },
        getOrderById: (orderId) async => ordersById[orderId],
      );

      expect(details, hasLength(2));
      expect(
        details.fold<double>(0, (sum, item) => sum + item.totalPaid),
        closeTo(125, 1e-9),
      );
      expect(
        details.fold<double>(0, (sum, item) => sum + item.totalInvoice),
        closeTo(105, 1e-9),
      );
      expect(details.first.breakfastInvoice, closeTo(24, 1e-9));
      expect(details.last.lunchInvoice, closeTo(56, 1e-9));
      expect(details.last.dinnerInvoice, closeTo(25, 1e-9));
    },
  );

  test('meal details reject a legacy order linked to two invoices', () async {
    expect(
      MealDetailsExportService.prepareDailyMealDetails(
        invoices: const [firstInvoice, secondInvoice],
        getOrderIdsForInvoice: (_) async => const [1],
        getOrderById: (orderId) async => ordersById[orderId],
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('同票订单缺日期或时段时整份明细失败，保留所有需补录的订单', () async {
    final rows = {
      1: breakfast,
      2: lunch.copyWith(id: 2, orderDate: null, createdAt: '2026-07-01'),
      3: dinner.copyWith(mealTime: null),
      4: breakfast.copyWith(id: 4, orderDate: '2026-02-29', mealTime: 'other'),
    };
    for (final fill in [true, false]) {
      await expectLater(
        MealDetailsExportService.prepareDailyMealDetails(
          invoices: const [firstInvoice, secondInvoice],
          getOrderIdsForInvoice: (id) async => id == 11 ? [1, 2] : [3, 4],
          getOrderById: (id) async => rows[id],
          fillMissingDates: fill,
        ),
        throwsA(
          isA<InvalidMealDetailsOrders>().having(
            (error) => {
              for (final issue in error.issues) issue.order.id: issue.fields,
            },
            '需要补录的订单和字段',
            {
              2: ['日期'],
              3: ['用餐时段'],
              4: ['日期', '用餐时段'],
            },
          ),
        ),
      );
    }
  });

  test('meal details do not count a duplicated invoice input twice', () async {
    final details = await MealDetailsExportService.prepareDailyMealDetails(
      invoices: const [firstInvoice, firstInvoice],
      getOrderIdsForInvoice: (_) async => const [1, 2],
      getOrderById: (orderId) async => ordersById[orderId],
    );

    expect(
      details.fold<double>(0, (sum, item) => sum + item.totalInvoice),
      closeTo(80, 1e-9),
    );
  });

  test('快捷用餐证明不能在查不到关联发票时漏掉勾选的一笔', () async {
    await expectLater(
      MealProofExportService.prepareMealProofItemsFromOrders(
        orders: const [breakfast, dinner],
        getInvoiceIdsForOrder: (id) async => id == 1 ? [11] : [],
        getInvoiceById: (_) async => null,
        getOrderIdsForInvoice: (_) async => [1],
        getOrderById: (id) async => ordersById[id],
      ),
      throwsA(isA<LedgerChanged>()),
    );
  });

  test('同票未选中的另一笔查不到时不能把整张发票分配给唯一选中的订单', () async {
    await expectLater(
      MealProofExportService.prepareMealProofItemsFromOrders(
        orders: const [breakfast],
        getInvoiceIdsForOrder: (_) async => [11],
        getInvoiceById: (_) async => firstInvoice,
        getOrderIdsForInvoice: (_) async => [1, 2],
        getOrderById: (_) async => null,
      ),
      throwsA(isA<LedgerChanged>()),
    );
  });

  test('关联订单缺失时阻止导出金额或时间不完整的三种材料', () async {
    Future<List<int>> links(int _) async => [1, 2];
    Future<Order?> order(int id) async => id == 1 ? breakfast : null;
    for (final prepare in [
      () => MealProofExportService.prepareMealProofItems(
        invoices: const [firstInvoice],
        getOrderIdsForInvoice: links,
        getOrderById: order,
      ),
      () => InvoiceExportService.prepareInvoiceExportItems(
        invoices: const [firstInvoice],
        getOrderIdsForInvoice: links,
        getOrderById: order,
      ),
      () => MealDetailsExportService.prepareDailyMealDetails(
        invoices: const [firstInvoice],
        getOrderIdsForInvoice: links,
        getOrderById: order,
      ),
    ]) {
      await expectLater(prepare(), throwsA(isA<LedgerChanged>()));
    }
  });

  test('order-based meal proof rejects more than one linked invoice', () async {
    expect(
      MealProofExportService.prepareMealProofItemsFromOrders(
        orders: const [breakfast],
        getInvoiceIdsForOrder: (_) async => const [11, 12],
        getInvoiceById: (_) async => firstInvoice,
        getOrderIdsForInvoice: (_) async => const [1],
        getOrderById: (orderId) async => ordersById[orderId],
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('order-based meal proof prorates against every linked order', () async {
    final items = await MealProofExportService.prepareMealProofItemsFromOrders(
      orders: const [breakfast],
      getInvoiceIdsForOrder: (_) async => const [11],
      getInvoiceById: (_) async => firstInvoice,
      getOrderIdsForInvoice: (_) async => const [1, 2],
      getOrderById: (orderId) async => ordersById[orderId],
    );

    expect(items, hasLength(1));
    expect(items.single.invoiceAmountDisplay, '24.00/80.00元');
  });

  test(
    'order-based meal proof rejects a relation removed mid-export',
    () async {
      await expectLater(
        MealProofExportService.prepareMealProofItemsFromOrders(
          orders: const [breakfast],
          getInvoiceIdsForOrder: (_) async => const [11],
          getInvoiceById: (_) async => firstInvoice,
          getOrderIdsForInvoice: (_) async => const [],
          getOrderById: (orderId) async => ordersById[orderId],
        ),
        throwsA(isA<StateError>()),
      );
    },
  );
}
