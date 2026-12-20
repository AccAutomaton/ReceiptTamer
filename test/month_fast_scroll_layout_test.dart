import 'dart:ui' show SemanticsAction;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoices_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/orders_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/ledger_month_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_card.dart';
import 'package:receipt_tamer/presentation/widgets/order/month_fast_scroll_bar.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_card.dart';

void main() {
  testWidgets('轻点浮动滑块按年份和月份跳转，跨年同月和日期不详可区分', (tester) async {
    final jumps = <int>[];
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              ListView(
                controller: controller,
                children: const [SizedBox(height: 3200)],
              ),
              MonthFastScrollBar(
                controller: controller,
                months: [
                  for (var month = 12; month > 0; month--)
                    DateTime(2026, month),
                  DateTime(2025, 12),
                  null,
                ],
                visibleIndex: 0,
                onScrubbing: (_) {},
                onJumpToIndex: jumps.add,
              ),
            ],
          ),
        ),
      ),
    );
    for (final (i, label) in ['2026年', '2025年', '2025年12月', '日期不详'].indexed) {
      controller.jumpTo(100.0 + i);
      await tester.pumpAndSettle();
      await tester.tap(_handle);
      await tester.pumpAndSettle();
      final option = find.bySemanticsLabel(label);
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
    }
    expect(jumps, [0, 12, 12, 13]);
    expect(tester.takeException(), isNull);
  });

  for (final invoice in [false, true]) {
    testWidgets('小横屏下${invoice ? '发票' : '订单'}的筛选、月份与首笔金额均在浮动导航上方', (
      tester,
    ) async {
      _setViewport(tester);
      tester.view.physicalSize = const Size(480, 320);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            invoiceRepositoryProvider.overrideWithValue(
              _FakeInvoiceRepository(_invoices),
            ),
            orderRepositoryProvider.overrideWithValue(
              _FakeOrderRepository(_orders),
            ),
          ],
          child: _largeTextApp(
            home: invoice ? const InvoicesScreen() : const OrdersScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = find.byType(LedgerEntryRow).first;
      final amount = find
          .descendant(of: first, matching: find.textContaining('¥'))
          .first;
      final clear = GlassNavigationBar.scrollClearance(tester.element(first));
      expect(tester.getBottomRight(amount).dy, lessThanOrEqualTo(320 - clear));
      expect(find.text('全部 2').hitTestable(), findsOneWidget);
      expect(find.byTooltip('搜索').hitTestable(), findsOneWidget);
      expect(find.byTooltip('筛选').hitTestable(), findsOneWidget);
      expect(find.byType(MonthFastScrollBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'orders fast scrollbar avoids bottom nav and balances the card gutter',
    (tester) async {
      _setViewport(tester);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(
              _FakeOrderRepository(_orders),
            ),
          ],
          child: const MaterialApp(home: OrdersScreen()),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      _expectFastScrollLayout(tester);
      // The system can switch from gestures to three-button navigation.
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.resetViewPadding);
      await tester.pumpAndSettle();
      _expectFastScrollLayout(tester);
      expect(find.byType(OrderCard), findsNothing);
    },
  );

  testWidgets(
    'invoices fast scrollbar avoids bottom nav and balances the card gutter',
    (tester) async {
      _setViewport(tester);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            invoiceRepositoryProvider.overrideWithValue(
              _FakeInvoiceRepository(_invoices),
            ),
          ],
          child: const MaterialApp(home: InvoicesScreen()),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      _expectFastScrollLayout(tester);
      expect(find.byType(InvoiceCard), findsNothing);
      expect(find.text('1 张'), findsNWidgets(2));
    },
  );

  testWidgets('orders ledger has no overflow at 360 width and 2x text', (
    tester,
  ) async {
    _setCompactViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(
            _FakeOrderRepository(_orders),
          ),
        ],
        child: _largeTextApp(home: const OrdersScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LedgerMonthSheetSliver), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  for (final reducedMotion in [true, false]) {
    testWidgets('长账本按需构建，跨越不等高账行后定位到月初（减少动画 $reducedMotion）', (tester) async {
      _setViewport(tester);
      final orders = [
        for (var month = 7; month >= 4; month--)
          for (var entry = 0; entry < 36; entry++)
            Order(
              id: month * 100 + entry,
              shopName: entry.isOdd != reducedMotion
                  ? '门店 $month-$entry'
                  : '很长很长的门店名称用于验证跳到其他月份后的第一笔订单 $month-$entry',
              amount: 25,
              orderDate: '2026-0$month-01',
              createdAt: '2026-0$month-01T12:00:00',
            ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderRepositoryProvider.overrideWithValue(
              _FakeOrderRepository(orders),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reducedMotion),
              child: child!,
            ),
            home: const OrdersScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final track = find.bySemanticsLabel('跳转月份');
      final list = find.byType(CustomScrollView);
      Future<void> tapMonth(int month) async {
        _showHandle(tester);
        await tester.pumpAndSettle();
        await tester.tap(_handle);
        await tester.pumpAndSettle();
        await tester.tap(find.text('$month月'));
      }

      for (final (index, month) in [7, 4, 5, 7].indexed) {
        if (index > 0) {
          await tapMonth(month);
          await tester.pumpAndSettle();
        }
        expect(tester.getSemantics(track).value, '2026年$month月');
        final title = find.text('2026 年 $month 月');
        expect(
          tester.getTopLeft(title).dy - tester.getTopLeft(list).dy,
          inInclusiveRange(0, 42),
        );
        final first = find.byKey(ValueKey('order-ledger-row-${month}00'));
        expect(first.hitTestable(), findsOneWidget);
        final header = find.ancestor(
          of: title,
          matching: find.byKey(LedgerMonthSheetSliver.headerSurfaceKey),
        );
        expect(
          tester.getTopLeft(first).dy,
          closeTo(tester.getBottomLeft(header).dy, .5),
        );
        expect(
          find.byType(LedgerEntryRow, skipOffstage: false).evaluate().length,
          lessThan(36),
          reason: '构建量应受可见区域和预载范围限制',
        );
        expect(tester.takeException(), isNull);
      }
      if (!reducedMotion) {
        await tapMonth(4);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 76));
        final finger = await tester.startGesture(tester.getCenter(list));
        await finger.moveBy(const Offset(0, -45));
        await tester.pump(const Duration(milliseconds: 160));
        await finger.up();
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(track).value,
          isNot('2026年4月'),
          reason: '触摸接管后不再校正旧的月份跳转',
        );
      }
    });
  }

  testWidgets('大字模式下滑块可拖到最后一个短月份，松手后淡出并保留读屏操作', (tester) async {
    _setCompactViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(
            _FakeOrderRepository(_manyOrders),
          ),
        ],
        child: _largeTextApp(home: const OrdersScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    final rail = find.byType(MonthFastScrollBar);
    final railRect = tester.getRect(rail);
    expect(tester.widget<MonthFastScrollBar>(rail).visibleIndex, 0);

    await tester.tapAt(Offset(railRect.right - 5, railRect.bottom - 2));
    await tester.pumpAndSettle();
    expect(scrollView.controller!.offset, 0, reason: '索引下方留白不触发跳转');
    expect(_handle.hitTestable(), findsNothing);
    _showHandle(tester);
    await tester.pumpAndSettle();
    await tester.longPress(_handle);
    await tester.pumpAndSettle();
    expect(find.text('2026年'), findsNothing, reason: '只长按预览，松开不打开月份面板');
    final finger = await tester.startGesture(tester.getCenter(_handle));
    await finger.moveTo(Offset(railRect.right - 16, railRect.bottom));
    await tester.pumpAndSettle();
    expect(find.text('2026年6月1日'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(_handle.hitTestable(), findsOneWidget);
    await finger.up();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('2026年6月1日'), findsNothing);
    expect(_handle.hitTestable(), findsNothing);

    expect(scrollView.controller!.offset, greaterThan(0));
    expect(find.text('2026 年 6 月'), findsOneWidget);
    expect(tester.widget<MonthFastScrollBar>(rail).visibleIndex, 1);
    expect(tester.getSemantics(find.bySemanticsLabel('跳转月份')).value, '2026年6月');
    tester.semantics.performAction(
      find.semantics.byLabel('跳转月份'),
      SemanticsAction.decrease,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<MonthFastScrollBar>(rail).visibleIndex, 0);
    expect(tester.getSemantics(find.bySemanticsLabel('跳转月份')).value, '2026年7月');
  });

  testWidgets('单月长账单按住预览吸顶栏下的第一笔日期，拖动跟手，轻点返回首笔', (tester) async {
    _setViewport(tester);
    final orders = [
      for (var day = 28; day > 0; day--)
        Order(
          id: day,
          shopName: day.isEven ? '小店' : '连锁餐饮名称较长时需要第二行才能完整展示的门店',
          amount: 22,
          orderDate: '2026-06-${day.toString().padLeft(2, '0')}',
          createdAt: '2026-06-01T12:00:00',
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(
            _FakeOrderRepository(orders),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const OrdersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final view = find.byType(CustomScrollView);
    final controller = tester.widget<CustomScrollView>(view).controller!;
    await tester.fling(view, const Offset(0, -460), 1600);
    await tester.pump(const Duration(milliseconds: 80));
    final finger = await tester.startGesture(tester.getCenter(_handle));
    final stopped = controller.offset;
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(controller.offset, stopped, reason: '接住滑块时停止列表惯性滚动');

    void expectPreview() {
      final top = tester
          .getBottomLeft(find.byKey(LedgerMonthSheetSliver.headerSurfaceKey))
          .dy;
      final first = orders.firstWhere((order) {
        final row = find.byKey(ValueKey('order-ledger-row-${order.id}'));
        return row.evaluate().isNotEmpty && tester.getCenter(row).dy > top;
      });
      expect(find.text('2026年6月${first.id}日'), findsOneWidget);
    }

    expectPreview();
    final y = tester.getCenter(_handle).dy;
    await finger.moveBy(const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(stopped));
    expect(tester.getCenter(_handle).dy, closeTo(y + 120, 1));
    expectPreview();
    await finger.up();
    await tester.pumpAndSettle();
    await tester.tap(_handle);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);

    // Leave only the very bottom of the first row below the pinned header.
    final header = find.byKey(LedgerMonthSheetSliver.headerSurfaceKey);
    final first = find.byKey(const ValueKey('order-ledger-row-28'));
    controller.jumpTo(
      tester.getBottomLeft(first).dy - tester.getBottomLeft(header).dy - 8,
    );
    await tester.pumpAndSettle();
    final held = await tester.startGesture(tester.getCenter(_handle));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('2026年6月27日'), findsOneWidget);
    await held.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('invoices ledger has no overflow at 360 width and 2x text', (
    tester,
  ) async {
    _setCompactViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(
            _FakeInvoiceRepository(_invoices),
          ),
        ],
        child: _largeTextApp(home: const InvoicesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LedgerMonthSheetSliver), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('订单筛选在空结果中仍可由全部恢复', (tester) async {
    _setViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          orderRepositoryProvider.overrideWithValue(
            _FilteringOrderRepository(_orders),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const OrdersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('订单列表'), findsOneWidget);
    expect(find.widgetWithText(LedgerFilterChip, '月份'), findsOneWidget);

    await tester.tap(find.widgetWithText(LedgerFilterChip, '月份'));
    await tester.pumpAndSettle();
    expect(find.text('开始月份'), findsOneWidget);
    expect(find.text('结束月份'), findsOneWidget);
    await tester.tap(find.text('1月'));
    await tester.pumpAndSettle();
    expect(find.text('${DateTime.now().year}年01月'), findsOneWidget);
    await tester.tap(find.text('1月'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(HyperAction, '确定'));
    await tester.pumpAndSettle();

    final monthLabel = '${DateTime.now().year}.01';
    expect(find.widgetWithText(LedgerFilterChip, monthLabel), findsOneWidget);
    final selectedMonthChip = find.widgetWithText(LedgerFilterChip, monthLabel);
    await tester.ensureVisible(selectedMonthChip);
    await tester.tap(selectedMonthChip);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(LedgerFilterChip, '月份'), findsOneWidget);

    await tester.tap(find.widgetWithText(LedgerFilterChip, '未关联 2'));
    await tester.pumpAndSettle();

    expect(find.text('无匹配订单'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('无匹配订单'), findsOneWidget);
    expect(find.text('清除筛选'), findsNothing);
    final allChip = find.widgetWithText(LedgerFilterChip, '全部 2');
    final allRect = tester.getRect(allChip);
    final stripRect = tester.getRect(find.byType(LedgerFilterStrip));
    expect(allRect.left, closeTo(stripRect.left, 0.01));
    expect(allRect.right, lessThanOrEqualTo(stripRect.right));
    await tester.tap(allChip);
    await tester.pumpAndSettle();

    expect(find.text('无匹配订单'), findsNothing);
    expect(find.byType(LedgerMonthSheetSliver), findsNWidgets(2));
  });

  testWidgets('发票列表提供月份筛选并可从选中项恢复全部', (tester) async {
    _setViewport(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          invoiceRepositoryProvider.overrideWithValue(
            _FilteringInvoiceRepository(_invoices),
          ),
        ],
        child: const MaterialApp(home: InvoicesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发票列表'), findsOneWidget);
    expect(find.widgetWithText(LedgerFilterChip, '月份'), findsOneWidget);

    await tester.tap(find.widgetWithText(LedgerFilterChip, '未关联 0'));
    await tester.pumpAndSettle();
    expect(find.text('无匹配发票'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('无匹配发票'), findsOneWidget);

    expect(find.text('清除筛选'), findsNothing);
    final allChip = find.widgetWithText(LedgerFilterChip, '全部 2');
    final allRect = tester.getRect(allChip);
    final stripRect = tester.getRect(find.byType(LedgerFilterStrip));
    expect(allRect.left, closeTo(stripRect.left, 0.01));
    expect(allRect.right, lessThanOrEqualTo(stripRect.right));
    await tester.tap(allChip);
    await tester.pumpAndSettle();

    expect(find.text('无匹配发票'), findsNothing);
    expect(find.byType(LedgerMonthSheetSliver), findsNWidgets(2));
  });
}

final _handle = find.byKey(MonthFastScrollBar.handleKey);

void _showHandle(WidgetTester tester) {
  final controller = tester
      .widget<CustomScrollView>(find.byType(CustomScrollView))
      .controller!;
  controller.jumpTo(controller.offset == 0 ? 1 : controller.offset - 1);
}

void _setViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _setCompactViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _largeTextApp({required Widget home}) {
  return MaterialApp(
    theme: AppTheme.lightTheme,
    builder: (context, child) {
      return MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      );
    },
    home: home,
  );
}

void _expectFastScrollLayout(WidgetTester tester) {
  final rail = find.byType(MonthFastScrollBar);
  // Keep the handle and date preview outside the viewport fade.
  expect(
    find.ancestor(of: rail, matching: find.byType(ScrollEdgeFog)),
    findsNothing,
  );
  final scrollBarRect = tester.getRect(rail);
  final layoutRect = tester.getRect(find.byType(CustomScrollView));
  final headerRect = tester.getRect(
    find.byKey(LedgerMonthSheetSliver.headerSurfaceKey).first,
  );
  final entriesRect = tester.getRect(
    find
        .descendant(
          of: find.byKey(LedgerMonthSheetSliver.entriesSurfaceKey).first,
          matching: find.byType(LedgerEntryRow),
        )
        .first,
  );
  final viewportBottom = tester.view.physicalSize.height;

  expect(
    scrollBarRect.bottom,
    viewportBottom - GlassNavigationBar.scrollClearance(tester.element(rail)),
  );
  expect(headerRect.left - layoutRect.left, 16);
  expect(entriesRect.left, headerRect.left);
  expect(entriesRect.right, headerRect.right);
  expect(layoutRect.right - headerRect.right, 16);
  expect(scrollBarRect.right, layoutRect.right);
  expect(_handle.hitTestable(), findsNothing);
}

const _orders = [
  Order(
    id: 1,
    shopName: 'A',
    amount: 20,
    orderDate: '2026-06-01',
    createdAt: '2026-06-01T12:00:00',
  ),
  Order(
    id: 2,
    shopName: 'B',
    amount: 30,
    orderDate: '2026-05-01',
    createdAt: '2026-05-01T12:00:00',
  ),
];

final _manyOrders = <Order>[
  for (var index = 1; index <= 9; index++)
    Order(
      id: index,
      shopName: '七月订单 $index',
      amount: 20 + index.toDouble(),
      orderDate: '2026-07-${index.toString().padLeft(2, '0')}',
      createdAt: '2026-07-01T12:00:00',
    ),
  const Order(
    id: 10,
    shopName: '六月订单',
    amount: 30,
    orderDate: '2026-06-01',
    createdAt: '2026-06-01T12:00:00',
  ),
];

const _invoices = [
  Invoice(
    id: 1,
    sellerName: 'A',
    totalAmount: 20,
    invoiceDate: '2026-06-01',
    createdAt: '2026-06-01T12:00:00',
  ),
  Invoice(
    id: 2,
    sellerName: 'B',
    totalAmount: 30,
    invoiceDate: '2026-05-01',
    createdAt: '2026-05-01T12:00:00',
  ),
];

class _FakeOrderRepository extends OrderRepository {
  _FakeOrderRepository(this._orders);

  final List<Order> _orders;

  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async => _orders;
}

class _FakeInvoiceRepository extends InvoiceRepository {
  _FakeInvoiceRepository(this._invoices);

  final List<Invoice> _invoices;

  @override
  Future<List<Invoice>> getAll({int? limit, int? offset}) async => _invoices;

  @override
  Future<List<Invoice>> getByOrderId(
    int orderId, {
    int? limit,
    int? offset,
  }) async => _invoices;

  @override
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) async => [1];

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async {
    return {for (final invoiceId in invoiceIds) invoiceId: 1};
  }
}

class _FilteringOrderRepository extends _FakeOrderRepository {
  _FilteringOrderRepository(super._orders);

  @override
  Future<List<Order>> search({
    String? shopName,
    String? orderNumber,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasLinkedInvoice,
    int? limit,
    int? offset,
  }) async {
    if (hasLinkedInvoice == false) return [];
    return _orders;
  }
}

class _FilteringInvoiceRepository extends _FakeInvoiceRepository {
  _FilteringInvoiceRepository(super._invoices);

  @override
  Future<List<Invoice>> getWithoutOrders() async => [];
}
