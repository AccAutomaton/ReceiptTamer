import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/uninvoiced_shop_summary.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/presentation/hyper/tab_header.dart';
import 'package:receipt_tamer/presentation/providers/home_overview_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/home/home_screen.dart';
import 'package:receipt_tamer/presentation/screens/home/receipt_illustration.dart';
import 'package:flutter_miuix/miuix.dart';

void main() {
  test(
    'home loader keeps the latest ten orders and batches their relations',
    () async {
      final orders = List<Order>.generate(
        12,
        (index) => Order(
          id: index + 1,
          shopName: '订单店铺 ${index + 1}',
          amount: 10 + index.toDouble(),
          orderNumber: 'ORDER-${index + 1}',
          mealTime: 'lunch',
          orderDate: index == 0 ? '2026-06-22' : null,
          createdAt:
              '2026-07-10T12:${(30 - index).toString().padLeft(2, '0')}:00',
        ),
      );
      final invoices = List<Invoice>.generate(
        7,
        (index) => Invoice(
          id: index + 101,
          sellerName: '发票销售方 ${index + 1}',
          totalAmount: 20 + index.toDouble(),
          invoiceNumber: 'INVOICE-${index + 1}',
          createdAt:
              '2026-07-10T12:${(19 - index * 2).toString().padLeft(2, '0')}:00',
        ),
      );
      final orderRepository = _HomeOrderRepository(orders);
      final invoiceRepository = _HomeInvoiceRepository(invoices);

      final overview = await HomeOverviewLoader(
        orderRepository: orderRepository,
        invoiceRepository: invoiceRepository,
      ).load();

      expect(
        orderRepository.requestedLimit,
        HomeOverviewLoader.recentOrderLimit,
      );
      expect(invoiceRepository.requestedLimit, isNull);
      expect(orderRepository.relationBatches, [
        orders.take(10).map((item) => item.id),
      ]);
      expect(invoiceRepository.relationBatches, isEmpty);
      expect(overview.orderCount, 12);
      expect(overview.invoiceCount, 7);
      expect(overview.uninvoicedShopCount, 2);
      expect(overview.uninvoicedOrderCount, 3);
      expect(overview.recentOrders, hasLength(10));
      expect(overview.recentOrders.map((item) => item.id), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        10,
      ]);
      expect(overview.recentOrders.first.hasInvoice, isTrue);
      expect(overview.recentOrders.first.orderDate, DateTime(2026, 6, 22));
      expect(overview.recentOrders[1].orderDate, isNull);
      expect(overview.recentOrders[1].hasInvoice, isFalse);
    },
  );

  test(
    'home projection refreshes after a main-ledger mutation completes',
    () async {
      final orderRepository = _HomeOrderRepository([
        const Order(
          id: 1,
          shopName: '原有订单',
          amount: 12,
          createdAt: '2026-07-10T12:00:00',
        ),
      ]);
      final invoiceRepository = _HomeInvoiceRepository(const []);
      final container = ProviderContainer(
        overrides: [
          orderRepositoryProvider.overrideWithValue(orderRepository),
          invoiceRepositoryProvider.overrideWithValue(invoiceRepository),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(homeOverviewProvider.future);
      orderRepository.items.add(
        const Order(
          id: 2,
          shopName: '新收录订单',
          amount: 18,
          createdAt: '2026-07-10T12:01:00',
        ),
      );
      await container.read(orderProvider.notifier).loadOrders();
      final refreshed = await container.read(homeOverviewProvider.future);

      expect(initial.orderCount, 1);
      expect(refreshed.orderCount, 2);
      expect(refreshed.recentOrders.first.id, 2);
    },
  );

  testWidgets(
    'home keeps one scroll, actionable totals and ten orders extending behind the dock',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final router = _router();
      addTearDown(router.dispose);
      await tester.pumpWidget(_testApp(router: router));
      await tester.pumpAndSettle();

      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(TabHeader), findsOneWidget);
      expect(find.byType(MiuixPullToRefresh), findsOneWidget);
      expect(find.text('用餐证明导出'), findsOneWidget);
      expect(find.text('待关联订单'), findsOneWidget);
      expect(find.text('发票导出'), findsOneWidget);
      expect(find.text('报销材料导出'), findsNothing);
      expect(find.text('最近订单'), findsOneWidget);
      expect(find.text('最近收录'), findsNothing);
      expect(find.text('6月'), findsOneWidget);
      expect(find.text('录入 7月'), findsNWidgets(9));
      expect(
        find.byTooltip('订单 2026年06月22日\n录入 2026年07月10日 00:00'),
        findsOneWidget,
      );
      expect(find.text('查看更多'), findsOneWidget);
      expect(find.text('10 条'), findsNothing);
      expect(
        find.byKey(const ValueKey('home-reimbursement-action')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('home-recent-orders-sheet')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'recent-order-',
              ),
        ),
        findsNWidgets(10),
      );

      final stats = ['order', 'invoice']
          .map(
            (name) =>
                tester.getRect(find.byKey(ValueKey('home-$name-stat-column'))),
          )
          .toList();
      expect(stats[1].width, closeTo(stats[0].width, 0.1));
      expect(find.text('订单总数'), findsOneWidget);
      expect(find.text('发票总数'), findsOneWidget);
      expect(find.text('2 家店铺'), findsOneWidget);
      expect(find.text('PDF'), findsNWidgets(2));
      expect(find.bySemanticsLabel('待关联订单，2 家店铺，3 笔订单'), findsOneWidget);
      expect(find.text('选择订单生成 PDF'), findsNothing);
      expect(find.text('选择发票生成 PDF'), findsNothing);
      expect(stats[0].right, lessThanOrEqualTo(stats[1].left));
      expect(find.byType(VerticalDivider), findsNothing);
      final assistant = find.byKey(
        const ValueKey('home-invoice-assistant-action'),
      );
      final art = find.descendant(
        of: assistant,
        matching: find.byType(ReceiptIllustration),
      );
      expect(art.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(art).dx,
        greaterThan(tester.getTopRight(find.text('2 家店铺')).dx),
      );
      expect(
        find.descendant(of: assistant, matching: find.text('笔')),
        findsOneWidget,
      );
      expect(
        tester.getRect(assistant).bottom,
        lessThanOrEqualTo(stats.first.top),
      );
      expect(
        find.descendant(
          of: assistant,
          matching: find.byKey(const ValueKey('home-assistant-action-mark')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: assistant, matching: find.byType(VerticalDivider)),
        findsNothing,
      );
      final mealProof = find.byKey(const ValueKey('home-meal-proof-action'));
      final invoiceExport = find.byKey(
        const ValueKey('home-invoice-export-action'),
      );
      expect(
        tester.getTopLeft(assistant).dy,
        lessThan(tester.getTopLeft(mealProof).dy),
      );
      expect(
        tester.getTopLeft(mealProof).dy,
        closeTo(tester.getTopLeft(invoiceExport).dy, 0.1),
      );
      expect(
        tester.getTopLeft(mealProof).dx,
        lessThan(tester.getTopLeft(invoiceExport).dx),
      );
      expect(
        tester.getSize(mealProof).width,
        closeTo(tester.getSize(invoiceExport).width, 0.1),
      );
      expect(tester.getSize(mealProof).height, greaterThanOrEqualTo(48));
      expect(
        tester.getTopRight(mealProof).dx,
        lessThan(tester.getTopLeft(invoiceExport).dx),
      );
      expect(
        tester.getCenter(assistant).dx,
        closeTo(
          tester
              .getCenter(find.byKey(const ValueKey('home-directory-card')))
              .dx,
          .1,
        ),
      );

      final tools = tester.getRect(
        find.byKey(const ValueKey('home-export-tools')),
      );
      final recentTop = tester
          .getTopLeft(find.byKey(const ValueKey('home-recent-orders-sheet')))
          .dy;
      expect(
        tools.top - stats.first.bottom,
        closeTo(recentTop - tools.bottom, 1),
      );
      expect(recentTop - tools.bottom, greaterThanOrEqualTo(14));
      expect(tester.getCenter(mealProof).dy, closeTo(tools.center.dy, .01));
      expect(tester.getCenter(invoiceExport).dy, closeTo(tools.center.dy, .01));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('矮横屏大字下长数字、店铺数和箭头仍在待关联入口内', (tester) async {
    tester.view.physicalSize = const Size(640, 425);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final router = _router();
    addTearDown(router.dispose);
    for (final (pending, shops) in [(23, 14), (128456, 14629)]) {
      await tester.pumpWidget(
        _testApp(
          router: router,
          overview: HomeOverview(
            orderCount: 260849,
            invoiceCount: 4900,
            uninvoicedOrderCount: pending,
            uninvoicedShopCount: shops,
            recentOrders: const [],
          ),
          scaler: const _LargeTextScaler(),
        ),
      );
      await tester.pumpAndSettle();
      final summary = tester.getRect(
        find.byKey(const ValueKey('home-invoice-assistant-action')),
      );
      expect(
        summary.right,
        lessThanOrEqualTo(
          tester
              .getTopLeft(find.byKey(const ValueKey('home-order-stat-column')))
              .dx,
        ),
      );
      for (final child in [
        find.text('待关联订单'),
        find.byKey(const ValueKey('home-assistant-action-mark')),
        find.text('$pending'),
        find.text('$shops 家店铺'),
      ]) {
        final rect = tester.getRect(child);
        expect(
          summary.inflate(.01).contains(rect.topLeft),
          isTrue,
          reason: child.toString(),
        );
        expect(
          summary.inflate(.01).contains(rect.bottomRight),
          isTrue,
          reason: child.toString(),
        );
      }
      expect(
        tester
            .getRect(find.text('$pending'))
            .overlaps(tester.getRect(find.text('$shops 家店铺'))),
        isFalse,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按插画可查看订单关联比例，滚动收起标题后仍可直接新增', (tester) async {
    tester.view.physicalSize = const Size(384, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_testApp(router: router));
    await tester.pumpAndSettle();
    final summary = find.bySemanticsLabel('待关联订单，2 家店铺，3 笔订单');
    expect(
      tester.getSemantics(summary).getSemanticsData().hint,
      '已关联 4 笔 · 待关联 43%',
    );
    await tester.longPress(find.byType(ReceiptIllustration));
    await tester.pumpAndSettle();
    final hint = find.text('已关联 4 笔 · 待关联 43%');
    expect(hint, findsOneWidget);
    expect(
      tester.getBottomLeft(hint).dy,
      lessThan(tester.getTopLeft(find.text('待关联订单')).dy),
    );
    final bar = find.byType(TabHeader);
    final expanded = tester.getSize(bar).height;
    final add = find.byKey(const ValueKey('home-add-action'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).height, lessThan(expanded));
    expect(add.hitTestable(), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('添加订单'), findsOneWidget);
    expect(find.text('添加发票'), findsOneWidget);
  });

  testWidgets('home routes every directory action and settings entry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_testApp(router: router));
    await tester.pumpAndSettle();

    const targets = <(ValueKey<String>, String)>[
      (ValueKey('home-order-stat-column'), '/orders'),
      (ValueKey('home-invoice-stat-column'), '/invoices'),
      (ValueKey('home-recent-orders-more'), '/orders'),
      (ValueKey('recent-order-1'), '/orders/1'),
      (ValueKey('home-meal-proof-action'), '/export/meal-proof'),
      (ValueKey('home-invoice-assistant-action'), '/invoice-assistant'),
      (ValueKey('home-invoice-export-action'), '/export/invoice'),
      (ValueKey('home-settings-action'), '/settings'),
    ];

    for (final (key, target) in targets) {
      // These are all visible initially. Forcing alignment to the top would
      // move a short target behind the pinned header.
      expect(find.byKey(key).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      expect(find.text('destination:$target'), findsOneWidget);

      router.go('/');
      await tester.pumpAndSettle();
    }
  });

  testWidgets('横屏大字首页的三项统计都在底部导航上方', (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_testApp(router: router, textScale: 2));
    await tester.pumpAndSettle();
    for (final label in ['订单总数', '发票总数', '2 家店铺']) {
      expect(
        tester.getBottomLeft(find.text(label)).dy,
        lessThan(240),
        reason: label,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页滑动后标题栏开启玻璃遮罩，回到顶端恢复', (tester) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_testApp(router: router));
    await tester.pumpAndSettle();
    bool? glass() =>
        tester.widget<TabHeader>(find.byType(TabHeader)).isContentScrolled;
    expect(glass(), isFalse);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -480));
    await tester.pumpAndSettle();
    expect(glass(), isTrue);

    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.pixels, greaterThan(0));
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(glass(), isFalse);
  });

  testWidgets('横屏首屏的三项统计和两处导出均留在导航栏上方且可点', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final router = _router();
    addTearDown(router.dispose);
    for (final size in [
      const Size(480, 320),
      const Size(640, 320),
      const Size(800, 360),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(_testApp(router: router, textScale: 2));
      await tester.pumpAndSettle();
      for (final key in [
        'home-order-stat-column',
        'home-invoice-stat-column',
        'home-invoice-assistant-action',
        'home-meal-proof-action',
        'home-recent-orders-more',
        'home-invoice-export-action',
      ]) {
        final option = find.byKey(ValueKey(key));
        expect(
          tester.getBottomRight(option).dy,
          lessThanOrEqualTo(size.height - 90),
          reason: '$key $size',
        );
        expect(option.hitTestable(), findsOneWidget);
        expect(tester.getSize(option).height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('首页账本读取失败时在横屏首屏提供重试操作', (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeOverviewProvider.overrideWithValue(
            AsyncError(StateError('local ledger'), StackTrace.empty),
          ),
        ],
        child: MaterialApp(
          home: const HomeScreen(),
          theme: AppTheme.lightTheme,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('账本加载失败'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('重试')).dy, lessThan(240));
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页新增在大字和横屏下可滚动到两个原有录入入口', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(_testApp(router: router, textScale: 2));
    await tester.pumpAndSettle();
    for (final (label, path) in [
      ('添加订单', '/orders/new'),
      ('添加发票', '/invoices/new'),
    ]) {
      await tester.tap(find.byKey(const ValueKey('home-add-action')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('destination:$path'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('glass_add_sheet')), findsNothing);
    }
  });

  testWidgets('空账本首屏直接展示业务入口和最近订单空态', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _testApp(router: router, overview: const HomeOverview.empty()),
    );
    await tester.pumpAndSettle();

    for (final label in ['待关联订单', '用餐证明导出', '发票导出', '最近订单', '暂无订单']) {
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
    await tester.tap(find.byKey(const ValueKey('home-add-action')));
    await tester.pumpAndSettle();
    expect(find.text('添加订单'), findsOneWidget);
    expect(find.text('添加发票'), findsOneWidget);
  });

  testWidgets('首页在 360dp 随系统大字号重排，统计与操作名称保持单行', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final router = _router();
    addTearDown(router.dispose);
    for (final scale in [1.3, 2.0]) {
      await tester.pumpWidget(_testApp(router: router, textScale: scale));
      await tester.pumpAndSettle();
      for (final label in ['首页', '订单总数', '发票总数', '待关联订单', '用餐证明导出', '发票导出']) {
        final text = tester.renderObject<RenderParagraph>(find.text(label));
        final boxes = text.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: label.length),
        );
        expect(
          boxes.last.top,
          closeTo(boxes.first.top, 0.5),
          reason: '$label @ $scale',
        );
      }
      final proof = tester.getRect(
        find.byKey(const ValueKey('home-meal-proof-action')),
      );
      final invoice = tester.getRect(
        find.byKey(const ValueKey('home-invoice-export-action')),
      );
      if (scale == 2) {
        expect(invoice.top, greaterThanOrEqualTo(proof.bottom));
      } else {
        expect(invoice.left, greaterThanOrEqualTo(proof.right));
      }
      expect(
        find.byKey(const ValueKey('home-recent-orders-sheet')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}

// 模拟 Android 大字设置，小字号的放大比例高于金额和标题。
final class _LargeTextScaler extends TextScaler {
  const _LargeTextScaler();
  @override
  double get textScaleFactor => 2;
  @override
  double scale(double fontSize) =>
      fontSize <= 16 ? fontSize * 2 : fontSize + 16;
}

Widget _testApp({
  required GoRouter router,
  HomeOverview? overview,
  double textScale = 1,
  TextScaler? scaler,
}) {
  return ProviderScope(
    overrides: [
      homeOverviewProvider.overrideWithValue(
        AsyncData(overview ?? _fixtureOverview),
      ),
    ],
    child: MaterialApp.router(
      theme: AppTheme.lightTheme,
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: scaler ?? TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
}

GoRouter _router() {
  Widget destination(BuildContext context, GoRouterState state) {
    return Scaffold(body: Center(child: Text('destination:${state.uri.path}')));
  }

  return GoRouter(
    routes: [
      GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
      GoRoute(path: '/settings', builder: destination),
      GoRoute(path: '/invoice-assistant', builder: destination),
      GoRoute(path: '/export', builder: destination),
      GoRoute(path: '/export/meal-proof', builder: destination),
      GoRoute(path: '/export/invoice', builder: destination),
      GoRoute(path: '/orders', builder: destination),
      GoRoute(path: '/orders/:id', builder: destination),
      GoRoute(path: '/invoices', builder: destination),
      GoRoute(path: '/invoices/:id', builder: destination),
    ],
  );
}

final _fixtureOverview = HomeOverview(
  orderCount: 7,
  invoiceCount: 3,
  uninvoicedOrderCount: 3,
  uninvoicedShopCount: 2,
  recentOrders: List.unmodifiable(
    List<RecentOrderItem>.generate(
      10,
      (index) => RecentOrderItem(
        id: index + 1,
        collectedAt: DateTime(2026, 7, 10 - index),
        orderDate: index == 0 ? DateTime(2026, 6, 22) : null,
        title: index.isEven ? '青禾餐食 · 测试店' : '云帆餐饮服务有限公司',
        amount: 20 + index.toDouble(),
        referenceNumber: 'ORDER-00$index',
        hasInvoice: index.isEven,
        mealTime: index.isEven ? 'lunch' : 'dinner',
      ),
    ),
  ),
);

class _HomeOrderRepository extends OrderRepository {
  _HomeOrderRepository(this.items);

  final List<Order> items;
  int? requestedLimit;
  final List<Iterable<int?>> relationBatches = [];

  @override
  Future<int> getCount() async => items.length;

  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async {
    final start = (offset ?? 0).clamp(0, items.length);
    final end = limit == null
        ? items.length
        : (start + limit).clamp(start, items.length);
    return List<Order>.of(items.sublist(start, end));
  }

  @override
  Future<List<Order>> getRecentlyCreated({int limit = 10}) async {
    requestedLimit = limit;
    final sorted = [...items]
      ..sort((left, right) => right.createdAt.compareTo(left.createdAt));
    return sorted.take(limit).toList(growable: false);
  }

  @override
  Future<List<UninvoicedShopSummary>> getUninvoicedShopSummaries({
    DateTime? startDate,
    DateTime? endDate,
  }) async => const [
    UninvoicedShopSummary(
      shopKey: 'A',
      displayName: '店铺 A',
      orderCount: 2,
      totalAmount: 20,
    ),
    UninvoicedShopSummary(
      shopKey: 'B',
      displayName: '店铺 B',
      orderCount: 1,
      totalAmount: 10,
    ),
  ];

  @override
  Future<Map<int, int>> getInvoiceCountsForOrders(List<int> orderIds) async {
    relationBatches.add(orderIds);
    return {for (final id in orderIds) id: id.isOdd ? 1 : 0};
  }
}

class _HomeInvoiceRepository extends InvoiceRepository {
  _HomeInvoiceRepository(this.items);

  final List<Invoice> items;
  int? requestedLimit;
  final List<Iterable<int?>> relationBatches = [];

  @override
  Future<int> getCount() async => items.length;

  @override
  Future<List<Invoice>> getRecentlyCreated({int limit = 10}) async {
    requestedLimit = limit;
    final sorted = [...items]
      ..sort((left, right) => right.createdAt.compareTo(left.createdAt));
    return sorted.take(limit).toList(growable: false);
  }

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async {
    relationBatches.add(invoiceIds);
    return {for (final id in invoiceIds) id: id.isOdd ? 2 : 0};
  }
}
