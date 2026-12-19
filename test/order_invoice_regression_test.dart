import 'dart:async';

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_detail_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoices_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/order_selector_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/invoice_selector_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_edit_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_edit_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_detail_screen.dart';

import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

void main() {
  for (final invoice in [true, false]) {
    testWidgets('${invoice ? '发票' : '订单'}的未保存输入可继续编辑或放弃，恢复原值不再询问', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => invoice
                            ? const InvoiceEditScreen(initialOrderIds: [7, 8])
                            : const OrderEditScreen(),
                      ),
                    ),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
      }

      await open();
      final field = find.byType(AppAmountField);
      await tester.enterText(field, '23.98');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(find.text('23.98'), findsOneWidget);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsOneWidget);
      await open();
      if (invoice) {
        await tester.enterText(field, '29');
      } else {
        await tester.ensureVisible(find.text('午餐'));
        await tester.tap(find.text('午餐'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('历史名称只在打开时读取，读取失败可以重试并回填', (tester) async {
    final repo = _RecoveringHistory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [invoiceRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: InvoiceEditScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.reads, 0);
    final picker = find.byTooltip('从历史记录选择');
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('读取历史失败，点按重试'));
    await tester.pumpAndSettle();
    expect(repo.reads, 2);
    await tester.tap(find.text('江畔'));
    await tester.pumpAndSettle();
    expect(find.text('江畔'), findsOneWidget);
  });

  testWidgets('订单读取中和记录缺失时不显示空表单，重新加载会恢复原记录', (tester) async {
    final records = <int, Order>{};
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(
            _FakeOrderRepository(records: records),
          ),
        ],
        child: const MaterialApp(home: OrderEditScreen(orderId: 42)),
      ),
    );
    expect(find.byType(HyperProgress), findsOneWidget);
    expect(find.text('保存'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('订单不存在或已被删除'), findsOneWidget);
    expect(find.text('选择图片'), findsNothing);
    records[42] = _order(id: 42);
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.text('Shop 42'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
  });

  testWidgets('发票关联未就绪时不能保存，切换记录后忽略早先请求的结果', (tester) async {
    final repo = _PendingInvoiceRelations();
    final id = ValueNotifier(1);
    addTearDown(id.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [invoiceRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: id,
            builder: (context, value, _) => InvoiceEditScreen(invoiceId: value),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('保存'), findsNothing);
    expect(find.byType(HyperProgress), findsOneWidget);
    id.value = 2;
    await tester.pumpAndSettle();
    expect(find.text('第二家'), findsOneWidget);
    expect(find.text('已选 2 笔'), findsOneWidget);
    repo.pending.complete([3]);
    await tester.pumpAndSettle();
    expect(find.text('第二家'), findsOneWidget);
    expect(find.text('已选 2 笔'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关联读取失败不会被当作空列表覆盖，支持重新加载', (tester) async {
    final repo = _PendingInvoiceRelations();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [invoiceRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: InvoiceEditScreen(invoiceId: 1)),
      ),
    );
    await tester.pump();
    repo.pending.completeError(StateError('read failure'));
    await tester.pumpAndSettle();
    expect(find.text('加载发票失败，请重试'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.text('第一家'), findsOneWidget);
    expect(find.text('已选 2 笔'), findsOneWidget);
  });

  testWidgets(
    'order selector totals include selected orders hidden by filters',
    (tester) async {
      final selectedOrder = _order(id: 1, amount: 42);
      final visibleOrder = _order(id: 2, amount: 8);
      final orderRepository = _FakeOrderRepository(
        records: {1: selectedOrder, 2: visibleOrder},
        visibleOrders: [visibleOrder],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(orderRepository),
          ],
          child: const MaterialApp(
            home: OrderSelectorScreen(selectedOrderIds: [1]),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已选 1 笔'), findsOneWidget);
      expect(find.text('合计 ¥42.00'), findsOneWidget);
      expect(find.text('Shop 1'), findsNothing);
      expect(find.text('Shop 2'), findsOneWidget);
      expect(find.text('确认'), findsOneWidget);
      await tester.tap(find.text('已选'));
      await tester.pumpAndSettle();
      expect(find.text('Shop 1'), findsOneWidget);
      expect(find.text('Shop 2'), findsNothing);
      await tester.tap(find.byType(HyperCheck));
      await tester.pumpAndSettle();
      expect(find.text('还没有选中订单'), findsOneWidget);
      expect(find.text('解除关联'), findsNothing);
      await tester.tap(find.text('查看全部订单'));
      await tester.pumpAndSettle();
      expect(find.text('Shop 2'), findsOneWidget);
    },
  );

  testWidgets(
    'narrow layout with an open keyboard keeps order checks and totals reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 564);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final order = _order(id: 9, amount: 43.25).copyWith(
        shopName: '滨江阿姨家常菜馆（火车站分店）',
        orderNumber: 'ORDER-20260717123456781234',
      );
      final orders = _FakeOrderRepository(
        records: {9: order},
        visibleOrders: [order],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [orderRepositoryProvider.overrideWithValue(orders)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const OrderSelectorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 235);
      await tester.pumpAndSettle();
      final scroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byType(HyperCheck),
        150,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(HyperCheck));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('合计 ¥43.25'),
        -120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('已选 1 笔'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'invoice picker ignores older matches after a faster number search',
    (tester) async {
      final current = _invoice(id: 8, invoiceNumber: 'ID-8765');
      final previous = _invoice(id: 7, invoiceNumber: 'ID-7712');
      final repository = _FakeInvoiceRepository(
        invoice: current,
        searchResults: [current],
      );
      final wait = Completer<List<Invoice>>();
      repository.pendingSearch['ID-'] = wait.future;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [invoiceRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(home: InvoiceSelectorScreen(orderId: 1)),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      await tester.enterText(field, 'ID-');
      await tester.pump();
      expect(repository.lastKeywordSearch, 'ID-');
      await tester.enterText(field, 'ID-8765');
      await tester.pumpAndSettle();
      expect(repository.lastKeywordSearch, 'ID-8765');
      expect(find.text('ID-8765'), findsNWidgets(2));
      wait.complete([previous]);
      await tester.pumpAndSettle();
      expect(find.text('ID-7712'), findsNothing);
      expect(find.text('ID-8765'), findsNWidgets(2));
    },
  );

  testWidgets(
    'linked order requires explicit transfer confirmation before selection',
    (tester) async {
      _useLargeTestSurface(tester);
      final linkedOrder = _order(id: 1, amount: 42);
      final sourceInvoice = _invoice(id: 7, invoiceNumber: 'SOURCE-7');
      final orderRepository = _FakeOrderRepository(
        records: {1: linkedOrder},
        visibleOrders: [linkedOrder],
        invoiceIdsByOrder: {
          1: {7},
        },
      );
      final invoiceRepository = _FakeInvoiceRepository(invoice: sourceInvoice);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(orderRepository),
            invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
          ],
          child: const MaterialApp(home: OrderSelectorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<HyperCheck>(find.byType(HyperCheck)).onChanged,
        isNull,
      );
      expect(find.text('当前关联：发票 SOURCE-7'), findsOneWidget);
      expect(find.text('转移关联'), findsOneWidget);
      expect(find.text('未选择订单'), findsOneWidget);

      await tester.tap(find.text('转移关联'));
      await tester.pumpAndSettle();

      expect(find.text('确认转移关联'), findsOneWidget);
      expect(find.text('原关联'), findsOneWidget);
      expect(find.text('转移至'), findsOneWidget);
      expect(find.text('¥42.00').hitTestable(), findsOneWidget);
      expect(find.text('发票 SOURCE-7'), findsOneWidget);
      expect(find.text('本次新发票'), findsOneWidget);

      await tester.tap(find.text('确认转移'));
      await tester.pumpAndSettle();

      expect(find.text('已选 1 笔'), findsOneWidget);
      expect(find.text('转移关联'), findsNothing);
    },
  );

  testWidgets(
    'only a confirmed transfer in the same ledger revision survives reopening',
    (tester) async {
      final order = _order(id: 11, amount: 24);
      final orders = _FakeOrderRepository(
        records: {11: order},
        visibleOrders: [order],
        invoiceIdsByOrder: {
          11: {7},
        },
      );
      final invoices = _FakeInvoiceRepository(
        invoice: _invoice(id: 7, invoiceNumber: 'SRC'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(orders),
            invoiceRepositoryProvider.overrideWithValue(invoices),
          ],
          child: MaterialApp(
            home: OrderSelectorScreen(
              selectedOrderIds: const [11, 11],
              draft: OrderTransferDraft(
                revision: LedgerCoordinator.revision,
                approvedIds: const {11},
                targetLabel: '目标发票',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('待转移 · 发票 SRC'), findsOneWidget);
      expect(find.text('合计 ¥24.00'), findsOneWidget);
      expect(find.text('转移关联'), findsNothing);
      LedgerCoordinator.didChange();
      await tester.tap(find.text('已选'));
      await tester.pumpAndSettle();
      expect(find.text('待转移 · 发票 SRC'), findsNothing);
      expect(find.text('转移关联'), findsOneWidget);
      expect(find.text('已选 1 笔'), findsOneWidget);
      expect(invoices.updatedInvoiceId, isNull);
    },
  );

  testWidgets('current invoice relation is not treated as a transfer', (
    tester,
  ) async {
    final linkedOrder = _order(id: 1, amount: 42);
    final currentInvoice = _invoice(id: 7);
    final orderRepository = _FakeOrderRepository(
      records: {1: linkedOrder},
      visibleOrders: [linkedOrder],
      invoiceIdsByOrder: {
        1: {7},
      },
    );
    final invoiceRepository = _FakeInvoiceRepository(invoice: currentInvoice);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(
          home: OrderSelectorScreen(selectedOrderIds: [1], excludeInvoiceId: 7),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已选 1 笔'), findsOneWidget);
    expect(find.text('转移关联'), findsNothing);
    expect(
      tester.widget<HyperCheck>(find.byType(HyperCheck)).onChanged,
      isNotNull,
    );
    await tester.tap(find.byType(HyperCheck));
    await tester.pumpAndSettle();
    expect(find.text('解除关联'), findsOneWidget);
    expect(find.text('确认'), findsNothing);
    expect(invoiceRepository.updatedInvoiceId, isNull);
  });

  testWidgets(
    'current invoice is marked and selecting it does not submit an update',
    (tester) async {
      final current = _invoice(id: 7, sellerName: '当前销售方');
      final invoices = _FakeInvoiceRepository(
        invoice: current,
        searchResults: [current],
        orderIdsByInvoice: const {
          7: [1, 2],
        },
      );
      final orders = _FakeOrderRepository(
        records: {1: _order(id: 1, amount: 42)},
        invoiceIdsByOrder: {
          1: {7},
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(orders),
            invoiceRepositoryProvider.overrideWithValue(invoices),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final result = await Navigator.of(context)
                      .push<InvoiceSelectorResult>(
                        MaterialPageRoute(
                          builder: (_) =>
                              const InvoiceSelectorScreen(orderId: 1),
                        ),
                      );
                  expect(result, isNull);
                },
                child: const Text('选择'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      expect(find.text('当前关联 · 共 2 笔'), findsOneWidget);
      await tester.tap(find.text('当前销售方'));
      await tester.pumpAndSettle();
      expect(find.text('选择'), findsOneWidget);
      expect(invoices.updatedInvoiceId, isNull);
    },
  );

  testWidgets('首次选票先核对，取消和确认期间的账本变化都不得写入', (tester) async {
    _useLargeTestSurface(tester);
    final target = _invoice(id: 8, sellerName: '合开销售方');
    final invoices = _FakeInvoiceRepository(
      invoice: target,
      searchResults: [target],
      orderIds: [2, 3],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(invoices),
          orderRepositoryProvider.overrideWithValue(
            _FakeOrderRepository(records: {1: _order(id: 1, amount: 36)}),
          ),
        ],
        child: const MaterialApp(home: InvoiceSelectorScreen(orderId: 1)),
      ),
    );
    await tester.pumpAndSettle();
    for (final step in ['取消', '变更', '提交']) {
      await tester.tap(find.text('合开销售方'));
      await tester.pumpAndSettle();
      expect(find.text('保留已关联的 2 笔订单'), findsOneWidget);
      expect(find.text('¥36.00'), findsOneWidget);
      expect(invoices.updatedOrderIds, isNull);
      if (step == '变更') LedgerCoordinator.didChange();
      await tester.tap(find.text(step == '取消' ? '取消' : '确认关联'));
      await tester.pumpAndSettle();
    }
    expect(invoices.updatedOrderIds, [2, 3, 1]);
  });

  testWidgets('order-side invoice selection also confirms relation transfer', (
    tester,
  ) async {
    _useLargeTestSurface(tester);
    final sourceInvoice = _invoice(
      id: 7,
      invoiceNumber: 'SOURCE-7',
      sellerName: '原销售方',
    );
    final targetInvoice = _invoice(
      id: 8,
      invoiceNumber: 'TARGET-8',
      sellerName: '目标销售方',
    );
    final orderRepository = _FakeOrderRepository(
      records: {1: _order(id: 1, amount: 36)},
      invoiceIdsByOrder: {
        1: {7},
      },
    );
    final invoiceRepository = _FakeInvoiceRepository(
      invoice: sourceInvoice,
      searchResults: [targetInvoice],
      orderIdsByInvoice: const {8: []},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(home: InvoiceSelectorScreen(orderId: 1)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('目标销售方'));
    await tester.pumpAndSettle();

    expect(find.text('确认转移关联'), findsOneWidget);
    expect(find.text('发票 SOURCE-7'), findsOneWidget);
    expect(find.text('发票 TARGET-8'), findsOneWidget);
    expect(invoiceRepository.updatedInvoiceId, isNull);

    await tester.tap(find.text('确认转移'));
    await tester.pumpAndSettle();

    expect(invoiceRepository.updatedInvoiceId, 8);
    expect(invoiceRepository.updatedOrderIds, [1]);
  });

  testWidgets('删除未关联订单先核对单号，取消后保留原记录', (tester) async {
    _useLargeTestSurface(tester);
    final orders = _FakeOrderRepository(records: {1: _order(id: 1)});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orders),
          invoiceRepositoryProvider.overrideWithValue(
            _FakeInvoiceRepository(invoice: null),
          ),
        ],
        child: const MaterialApp(home: OrderDetailScreen(orderId: 1)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新增并关联发票'), findsOneWidget);
    expect(find.text('关联已有发票'), findsOneWidget);
    expect(find.text('更换发票'), findsNothing);
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除订单？'), findsOneWidget);
    expect(find.text('订单号 ORDER-1'), findsOneWidget);
    expect(find.textContaining('将解除关联'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('订单详情'), findsOneWidget);
    expect(orders.records, contains(1));
  });

  testWidgets('删除合开发票只提示保留实际关联笔数，确认前账本变化会中止删除', (tester) async {
    _useLargeTestSurface(tester);
    final bills = _FakeInvoiceRepository(
      invoice: _invoice(id: 7),
      orderIds: [1, 2],
    );
    final orders = _FakeOrderRepository(
      records: {1: _order(id: 1), 2: _order(id: 2)},
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orders),
          invoiceRepositoryProvider.overrideWithValue(bills),
        ],
        child: const MaterialApp(home: InvoiceDetailScreen(invoiceId: 7)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除发票？'), findsOneWidget);
    expect(find.text('发票号 INVOICE-7'), findsOneWidget);
    expect(find.text('将解除关联，保留 2 笔订单。'), findsOneWidget);
    LedgerCoordinator.didChange();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(bills.deletions, 0);
    expect(find.text('发票详情'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing records show retryable detail states', (tester) async {
    final orderRepository = _FakeOrderRepository(records: {});
    final invoiceRepository = _FakeInvoiceRepository(invoice: null);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [orderRepositoryProvider.overrideWithValue(orderRepository)],
        child: const MaterialApp(home: OrderDetailScreen(orderId: 404)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('订单不存在或已被删除'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(find.byType(HyperProgress), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(home: InvoiceDetailScreen(invoiceId: 404)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发票不存在或已被删除'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(find.byType(HyperProgress), findsNothing);
  });

  testWidgets('detail screens explicitly show missing attachments', (
    tester,
  ) async {
    final orderRepository = _FakeOrderRepository(
      records: {1: _order(id: 1, imagePath: 'missing-order-image.jpg')},
    );
    final invoiceRepository = _FakeInvoiceRepository(
      invoice: _invoice(id: 7, imagePath: 'missing-invoice-image.jpg'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(home: OrderDetailScreen(orderId: 1)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('图片不存在'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(home: InvoiceDetailScreen(invoiceId: 7)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('图片不存在'), findsOneWidget);
  });

  testWidgets('发票详情预选原订单，解除时只写关系，取消保留订单和发票', (tester) async {
    _useLargeTestSurface(tester);
    final orders = _FakeOrderRepository(records: {1: _order(id: 1)});
    final bills = _FakeInvoiceRepository(
      invoice: _invoice(id: 7),
      orderIds: [1],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const InvoiceDetailScreen(invoiceId: 7),
        ),
        GoRoute(
          path: '/orders/select',
          builder: (context, state) {
            expect(state.uri.queryParameters, {
              'selectedIds': '1',
              'excludeInvoiceId': '7',
            });
            return Scaffold(
              body: TextButton(
                onPressed: () =>
                    context.pop(OrderSelectorResult(selectedOrderIds: [])),
                child: const Text('清空选择'),
              ),
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(bills),
          orderRepositoryProvider.overrideWithValue(orders),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    for (final action in ['取消', '解除关联']) {
      await tester.tap(find.text('管理关联'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空选择'));
      await tester.pumpAndSettle();
      expect(find.text('解除 1 笔关联，订单仍会保留'), findsOneWidget);
      expect(bills.updatedOrderIds, isNull);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(bills.updatedInvoiceId, 7);
    expect(bills.updatedOrderIds, isEmpty);
    expect(bills.deletions, 0);
    expect(orders.records, contains(1));
  });

  testWidgets('invoice detail reloads related orders after returning', (
    tester,
  ) async {
    _useLargeTestSurface(tester);
    final orderRepository = _FakeOrderRepository(records: {1: _order(id: 1)});
    final invoiceRepository = _FakeInvoiceRepository(
      invoice: _invoice(id: 7),
      orderIds: [1],
    );
    final router = GoRouter(
      initialLocation: '/invoices/7',
      routes: [
        GoRoute(
          path: '/invoices/:id',
          builder: (context, state) => const InvoiceDetailScreen(invoiceId: 7),
        ),
        GoRoute(
          path: '/orders/:id',
          builder: (context, state) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {
                  orderRepository.records.remove(1);
                  context.pop();
                },
                child: const Text('删除模拟订单并返回'),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shop 1'), findsOneWidget);

    await tester.ensureVisible(find.text('Shop 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shop 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除模拟订单并返回'));
    await tester.pumpAndSettle();

    expect(find.text('Shop 1'), findsNothing);
  });

  testWidgets('invoice list uses one keyword for number-or-seller search', (
    tester,
  ) async {
    _useLargeTestSurface(tester);
    final invoiceRepository = _FakeInvoiceRepository(
      invoice: _invoice(id: 7, invoiceNumber: 'FP-7788'),
      searchResults: [_invoice(id: 7, invoiceNumber: 'FP-7788')],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
        child: const MaterialApp(home: InvoicesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('销售方或发票号'), findsOneWidget);

    await tester.enterText(find.byType(MiuixTextField).last, 'FP-7788');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();

    expect(invoiceRepository.lastKeywordSearch, 'FP-7788');
    expect(find.text('发票号 FP-7788'), findsOneWidget);
  });
}

void _useLargeTestSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1080, 1920);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Order _order({
  required int id,
  double amount = 10,
  String imagePath = 'missing-order.jpg',
}) {
  return Order(
    id: id,
    imagePath: imagePath,
    shopName: 'Shop $id',
    amount: amount,
    orderDate: '2026-07-17',
    mealTime: 'lunch',
    orderNumber: 'ORDER-$id',
    createdAt: '2026-07-17T12:00:00',
    updatedAt: '2026-07-17T12:00:00',
  );
}

Invoice _invoice({
  required int id,
  String imagePath = 'missing-invoice.jpg',
  String invoiceNumber = 'INVOICE-7',
  String sellerName = 'Seller',
}) {
  return Invoice(
    id: id,
    imagePath: imagePath,
    invoiceNumber: invoiceNumber,
    invoiceDate: '2026-07-17',
    totalAmount: 10,
    sellerName: sellerName,
    createdAt: '2026-07-17T12:00:00',
    updatedAt: '2026-07-17T12:00:00',
  );
}

class _FakeOrderRepository extends OrderRepository {
  _FakeOrderRepository({
    required this.records,
    this.visibleOrders = const [],
    this.invoiceIdsByOrder = const {},
  });

  final Map<int, Order> records;
  final List<Order> visibleOrders;
  final Map<int, Set<int>> invoiceIdsByOrder;

  @override
  Future<Order?> getById(int id) async => records[id];

  @override
  Future<List<Order>> getByIds(List<int> ids) async => [
    for (final id in ids)
      if (records[id] != null) records[id]!,
  ];

  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async =>
      records.values.toList(growable: false);

  @override
  Future<List<int>> getInvoiceIdsForOrder(int orderId) async =>
      invoiceIdsByOrder[orderId]?.toList(growable: false) ?? const [];

  @override
  Future<Map<int, Set<int>>> getInvoiceIdsForOrders(List<int> orderIds) async {
    return {
      for (final orderId in orderIds) orderId: {...?invoiceIdsByOrder[orderId]},
    };
  }

  @override
  Future<List<Order>> searchWithInvoiceRelation({
    String? keyword,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasInvoice,
    int? excludeInvoiceId,
  }) async => visibleOrders;
}

class _FakeInvoiceRepository extends InvoiceRepository {
  _FakeInvoiceRepository({
    required this.invoice,
    this.orderIds = const [],
    this.searchResults = const [],
    this.orderIdsByInvoice = const {},
  });

  int deletions = 0;
  @override
  Future<int> delete(int id) async => ++deletions;

  final Invoice? invoice;
  final List<int> orderIds;
  final List<Invoice> searchResults;
  final pendingSearch = <String, Future<List<Invoice>>>{};
  final Map<int, List<int>> orderIdsByInvoice;
  String? lastKeywordSearch;
  int? updatedInvoiceId;
  List<int>? updatedOrderIds;

  @override
  Future<Invoice?> getById(int id) async => invoice?.id == id
      ? invoice
      : searchResults.where((item) => item.id == id).firstOrNull;

  @override
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) async =>
      List.of(orderIdsByInvoice[invoiceId] ?? orderIds);

  @override
  Future<int> getOrderCountForInvoice(int invoiceId) async =>
      (orderIdsByInvoice[invoiceId] ?? orderIds).length;

  @override
  Future<void> updateOrderRelations(int invoiceId, List<int> orderIds) async {
    updatedInvoiceId = invoiceId;
    updatedOrderIds = List.of(orderIds);
  }

  @override
  Future<List<Invoice>> getByOrderId(
    int orderId, {
    int? limit,
    int? offset,
  }) async => const [];

  @override
  Future<List<Invoice>> getAll({int? limit, int? offset}) async => const [];

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async {
    return {
      for (final invoiceId in invoiceIds)
        invoiceId: orderIdsByInvoice[invoiceId]?.length ?? 0,
    };
  }

  @override
  Future<List<Invoice>> search({
    String? keyword,
    String? invoiceNumber,
    String? sellerName,
    int? orderId,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasLinkedOrder,
    int? limit,
    int? offset,
  }) async {
    lastKeywordSearch = keyword;
    if (pendingSearch[keyword] case final future?) return future;
    return searchResults;
  }
}

class _PendingInvoiceRelations extends InvoiceRepository {
  final pending = Completer<List<int>>();
  @override
  Future<Invoice?> getById(int id) async =>
      _invoice(id: id, sellerName: id == 1 ? '第一家' : '第二家');
  @override
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) async {
    if (invoiceId == 1 && !pending.isCompleted) return pending.future;
    return [5, 6];
  }
}

class _RecoveringHistory extends InvoiceRepository {
  int reads = 0;
  @override
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() async {
    if (++reads == 1) throw StateError('busy');
    return const [
      {'seller_name': '江畔', 'count': 2},
    ];
  }
}
