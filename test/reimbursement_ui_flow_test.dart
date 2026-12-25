import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/uninvoiced_shop_summary.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/reimbursement_snapshot.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/providers/export_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_export_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/ledger_data_revision_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/reimbursement_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/export_options_screen.dart';
import 'package:receipt_tamer/presentation/screens/export/invoice_amount_dialog.dart';
import 'package:receipt_tamer/presentation/screens/export/reimbursement_check_screen.dart';
import 'package:receipt_tamer/presentation/screens/export/reimbursement_screen.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_edit_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_edit_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';
import 'package:receipt_tamer/presentation/widgets/main_shell.dart';
import 'package:receipt_tamer/router/app_router.dart';

void main() {
  const storageChannel = MethodChannel('com.acautomaton.receipt.tamer/storage');

  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'update_last_check_time': DateTime.now().millisecondsSinceEpoch,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
          if (call.method == 'listSubDirectories') return <dynamic>[];
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, null);
  });

  test('三种材料用同一份已确认记录，缺失、漏选同票订单或多选无关订单均拒绝', () async {
    final fixture = _Fixture(
      orders: [for (var id = 1; id <= 3; id++) _order(id, '2026-06-10')],
      invoices: [_invoice(10, '2026-06-11'), _invoice(11, '2026-06-11')],
      orderIdsByInvoice: const {
        10: {1, 2},
        11: {3},
        12: {4},
        13: {1},
        14: {3},
      },
    );
    addTearDown(fixture.dispose);
    Future<ReimbursementSnapshot> load(List<int> invoices, List<int> orders) =>
        ReimbursementSnapshot.load(
          invoiceRepository: fixture.invoices,
          orderRepository: fixture.orders,
          invoiceIds: invoices,
          orderIds: orders,
        );
    final batch = await load([11, 10, 10], [3, 2, 1]);
    expect(batch.invoices.map((item) => item.id), [11, 10]);
    expect(await batch.orderIdsForInvoice(10), unorderedEquals([1, 2]));
    expect((await batch.order(2))?.id, 2);
    for (final (invoices, orders) in <(List<int>, List<int>)>[
      ([], []),
      ([10], [1]),
      ([10], [1, 2, 3]),
      ([10], [1, 3]),
      ([10, 13], [1, 2]),
      ([14], [3]),
      ([12], [4]),
    ]) {
      await expectLater(load(invoices, orders), throwsA(isA<LedgerChanged>()));
    }
  });

  testWidgets('无选择直接去选单，旧链接只使用本次指定单据的真实关联', (tester) async {
    final fixture = _Fixture(
      orders: [
        _order(1, '2026-06-10'),
        _order(2, '2026-06-10'),
        _order(3, '2026-06-11'),
      ],
      invoices: [_invoice(10, '2026-06-10'), _invoice(11, '2026-06-11')],
      invoiceIdsByOrder: const {
        1: {10},
        2: {10},
        3: {11},
      },
      orderIdsByInvoice: const {
        10: {1, 2},
        11: {3},
      },
    );
    final router = await _openReimbursement(tester, fixture);
    router.go('/export/options');
    await _pumpRoute(tester);
    expect(find.text('开始导出'), findsNothing);
    await tester.tap(find.text('选择报销单据'));
    await _pumpRoute(tester);
    expect(find.byType(ReimbursementScreen), findsOneWidget);
    await fixture.notifier.initializeRange(
      DateTime(2026, 6, 10),
      DateTime(2026, 6, 10),
    );
    router.go('/export/options?invoiceIds=11');
    await tester.pumpAndSettle();
    expect(find.text('1 张发票 · 1 笔订单'), findsOneWidget);
    router.go('/export/options?orderIds=1,2,3');
    await tester.pumpAndSettle();
    expect(find.text('2 张发票 · 3 笔订单'), findsOneWidget);
    router.go('/export/options?invoiceIds=10&orderIds=1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始导出'));
    await tester.pumpAndSettle();
    expect(find.text('重新选择报销单据'), findsOneWidget);
    expect(find.text('导出结果'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('生产路由将助手放在五个主分支中央，并把设置与报销子步骤放在壳外', () {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    final router = fixture.container.read(routerProvider);
    addTearDown(router.dispose);

    final rootRoutes = router.configuration.routes;
    final shell = rootRoutes.whereType<StatefulShellRoute>().single;
    expect(shell.branches, hasLength(5));
    expect(
      shell.branches.map((branch) => (branch.routes.single as GoRoute).path),
      <String>['/', '/orders', '/assistant', '/invoices', '/export'],
    );

    final reimbursementRoute = shell.branches.last.routes.single as GoRoute;
    expect(reimbursementRoute.name, 'export');

    final settingsRoute = rootRoutes.whereType<GoRoute>().singleWhere(
      (route) => route.path == '/settings',
    );
    expect(settingsRoute.name, 'settings');
    expect(
      shell.branches
          .expand((branch) => branch.routes)
          .whereType<GoRoute>()
          .any((route) => route.path == '/settings'),
      isFalse,
    );

    for (final path in <String>[
      '/export',
      '/export/check',
      '/export/options',
      '/invoice-assistant',
    ]) {
      expect(
        router.configuration.findMatch(Uri.parse(path)).isError,
        isFalse,
        reason: '$path 应该由生产路由直接匹配',
      );
    }
  });

  test('同票联动提示只统计本次实际新增和移除的订单', () async {
    final fixture = _Fixture(
      orders: <Order>[
        _order(1, '2026-07-12'),
        _order(2, '2026-07-11'),
        _order(3, '2026-07-10'),
        _order(4, '2026-07-09'),
        _order(5, '2026-07-08'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{101},
        3: <int>{102},
        4: <int>{102},
        5: <int>{102},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 2},
        102: <int>{3, 4, 5},
      },
    );
    addTearDown(fixture.dispose);
    final notifier = fixture.container.read(exportProvider.notifier);

    await notifier.loadAvailableOrders();

    expect(await notifier.toggleSelection(1), '另有 1 笔同票订单一并选中');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 2);

    expect(await notifier.toggleSelection(3), '另有 2 笔同票订单一并选中');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 5);

    expect(await notifier.toggleSelection(3), '另有 2 笔同票订单一并取消');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 2);

    expect(await notifier.toggleSelection(1), '另有 1 笔同票订单一并取消');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 0);
  });

  test('全选和反选按集合差值计算，并保持订单计数去重', () async {
    expect(
      const ExportState(
        selectedIds: <int>{1, 2},
        cascadeIds: <int>{2, 3},
      ).totalSelectedCount,
      3,
    );

    final fixture = _Fixture(
      orders: <Order>[
        _order(1, '2026-07-12'),
        _order(2, '2026-06-11'),
        _order(3, '2026-07-10'),
        _order(4, '2026-06-09'),
        _order(5, '2026-06-08'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{101},
        3: <int>{102},
        4: <int>{102},
        5: <int>{102},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 2},
        102: <int>{3, 4, 5},
      },
    );
    addTearDown(fixture.dispose);
    final notifier = fixture.container.read(exportProvider.notifier);

    await notifier.setDateRange(DateTime(2026, 7, 1), DateTime(2026, 7, 31));
    expect(await notifier.toggleSelection(1), '另有 1 笔同票订单一并选中');

    expect(await notifier.selectAll(), '另有 2 笔同票订单一并选中');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 5);

    expect(await notifier.invertSelection(), '另有 3 笔同票订单一并取消');
    expect(fixture.container.read(exportProvider).totalSelectedCount, 0);
  });

  testWidgets('生产路由打开报销、关联检查和无参数材料选项', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: <Order>[
        _order(1, '2026-06-10'),
        _order(2, '2026-06-11'),
        _order(3, '2026-05-31'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{102},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 3},
        102: <int>{2},
      },
    );
    await fixture.notifier.initializeRange(
      DateTime(2026, 6, 1),
      DateTime(2026, 6, 30),
    );
    final router = await _openReimbursement(tester, fixture);

    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(ReimbursementScreen), findsOneWidget);

    router.go('/export/check');
    await _pumpRoute(tester);
    expect(find.byType(ReimbursementCheckScreen), findsOneWidget);

    router.go('/export/options');
    await _pumpRoute(tester);
    expect(find.byType(ExportOptionsScreen), findsOneWidget);
    expect(find.text('2 张发票 · 3 笔订单'), findsOneWidget);
  });

  testWidgets('大字下账页穿过合计栏，最后一条能滚到合计栏上方并被选中', (tester) async {
    _usePhoneViewport(tester);
    tester.view.physicalSize = const Size(360, 780);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = _Fixture(
      orders: [for (var i = 1; i <= 10; i++) _order(i, '2026-07-${25 - i}')],
      invoices: [_invoice(101, '2026-07-26')],
      invoiceIdsByOrder: const {
        10: {101},
      },
      orderIdsByInvoice: const {
        101: {10},
      },
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementScreen()),
    );
    await tester.pumpAndSettle();
    final feed = find.byKey(const PageStorageKey('reimbursement-order-scroll'));
    final next = find.byKey(const ValueKey('reimbursement-export-next'));
    expect(tester.getBottomLeft(feed).dy, 780);
    final scrollable = find
        .descendant(of: feed, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    for (var i = 0; i < 3 && position.extentAfter > 0; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    final last = find.byKey(const ValueKey('reimbursement-order-10'));
    expect(tester.getBottomLeft(last).dy, lessThan(tester.getTopLeft(next).dy));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(fixture.container.read(exportProvider).totalSelectedCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('报销首页默认按订单选择，同票订单联动并可切换按发票导出', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: <Order>[
        _order(1, '2026-07-12'),
        _order(2, '2026-07-10'),
        _order(3, '2026-07-08'),
      ],
      invoices: <Invoice>[
        _invoice(101, '2026-07-13'),
        _invoice(102, '2026-07-11'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{102},
        3: <int>{101},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 3},
        102: <int>{2},
      },
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementScreen()),
    );
    await tester.pumpAndSettle();

    expect(fixture.state.hasRange, isFalse);
    expect(find.text('按订单导出'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reimbursement-order-ledger')),
      findsOneWidget,
    );
    final basisControl = find.byKey(
      const ValueKey('reimbursement-export-basis'),
    );
    expect(tester.getCenter(basisControl).dx, closeTo(206, 0.5));
    expect(
      find.byKey(const ValueKey('clear-reimbursement-date-filter')),
      findsNothing,
    );
    expect(find.text('报销周期'), findsNothing);
    expect(find.text('选择订单后，同票订单将一并选中'), findsNothing);

    final firstOrder = find.byKey(const ValueKey('reimbursement-order-1'));
    await tester.ensureVisible(firstOrder);
    await tester.tap(firstOrder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    final cascadeNotice = find.byKey(
      const ValueKey('reimbursement-cascade-notice'),
    );
    expect(cascadeNotice, findsOneWidget);
    expect(find.text('另有 1 笔同票订单一并选中'), findsOneWidget);
    expect(
      tester.getTopLeft(cascadeNotice).dy,
      lessThan(tester.getTopLeft(basisControl).dy),
    );
    final noticeMaterial = tester.widget<GlassSurface>(cascadeNotice);
    expect(noticeMaterial.preset, GlassSurfacePreset.floating);
    expect(noticeMaterial.fillColor, isNot(AppPalette.actionPrimary));

    expect(find.text('同票带入'), findsOneWidget);
    expect(find.text('2 笔订单 · 1 张发票'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 240));
    expect(cascadeNotice, findsNothing);

    expect(find.byTooltip('导出选择规则'), findsNothing);
    final selected = find.byKey(
      const ValueKey('reimbursement-selection-summary'),
    );
    await tester.longPress(selected);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('同票订单一并选中')).dy,
      lessThan(tester.getTopLeft(selected).dy),
    );
    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();

    expect(find.text('按发票导出'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reimbursement-invoice-ledger')),
      findsOneWidget,
    );
    expect(find.text('关联 2 笔订单'), findsOneWidget);
    await tester.longPress(selected);
    await tester.pumpAndSettle();
    expect(find.text('关联订单自动带入'), findsOneWidget);

    final firstInvoice = find.byKey(
      const ValueKey('reimbursement-invoice-101'),
    );
    await tester.ensureVisible(firstInvoice);
    await tester.tap(firstInvoice);
    await tester.pumpAndSettle();
    expect(find.text('1 张发票 · 2 笔订单'), findsOneWidget);
  });

  testWidgets('订单和发票筛选后持续披露隐藏选择，并提供清空选择入口', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: <Order>[_order(1, '2026-07-12'), _order(2, '2026-06-11')],
      invoices: <Invoice>[
        _invoice(101, '2026-07-13'),
        _invoice(102, '2026-06-11'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{102},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1},
        102: <int>{2},
      },
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementScreen()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reimbursement-order-1')));
    await tester.pumpAndSettle();
    await fixture.container
        .read(exportProvider.notifier)
        .setDateRange(DateTime(2026, 6, 1), DateTime(2026, 6, 30));
    await tester.pumpAndSettle();

    expect(find.text('2026/6/1—6/30'), findsOneWidget);
    expect(find.text('已选 1 笔，其中 1 笔不在当前筛选范围内'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('clear-reimbursement-date-filter')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('clear-reimbursement-selection')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('reimbursement-order-1')), findsNothing);

    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();
    fixture.container.read(invoiceExportProvider.notifier).toggleSelection(101);
    await fixture.container
        .read(invoiceExportProvider.notifier)
        .setDateRange(DateTime(2026, 6, 1), DateTime(2026, 6, 30));
    await tester.pumpAndSettle();

    expect(find.text('已选 1 张，其中 1 张不在当前筛选范围内'), findsOneWidget);
    final clearSelection = find.byKey(
      const ValueKey('clear-reimbursement-selection'),
    );
    await tester.ensureVisible(clearSelection);
    await tester.pumpAndSettle();
    await tester.tap(clearSelection);
    await tester.pumpAndSettle();
    expect(find.text('已选 0 张'), findsOneWidget);
    expect(
      fixture.container.read(invoiceExportProvider).selectedInvoiceIds,
      isEmpty,
    );
  });

  testWidgets('从订单操作区核对全期，独立确认同票订单并返回原先的手选清单', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: [
        _order(1, '2026-06-11'),
        _order(2, '2026-05-03'),
        _order(3, '2026-04-18'),
      ],
      invoices: [_invoice(11, '2026-06-13'), _invoice(12, '2026-04-19')],
      invoiceIdsByOrder: const {
        1: {11},
        2: {11},
        3: {12},
      },
      orderIdsByInvoice: const {
        11: {1, 2},
        12: {3},
      },
    );
    final router = await _openReimbursement(tester, fixture);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('检查关联'));
    expect(find.text('选择日期范围'), findsOneWidget);
    await tap(find.text('取消'));
    expect(fixture.state.hasRange, isFalse);
    await tap(find.byKey(const ValueKey('reimbursement-order-3')));
    final orders = fixture.container.read(exportProvider.notifier);
    final start = DateTime(2026, 6);
    final end = DateTime(2026, 6, 30);
    await orders.setDateRange(start, end);
    await tester.pumpAndSettle();
    await tap(find.text('检查关联'));
    expect(fixture.state.startDate, start);
    expect(fixture.state.endDate, end);
    expect(fixture.state.closureOrderIds, {1, 2});
    expect(fixture.state.canContinue, isFalse);
    await tap(find.byTooltip('选择核对日期'));
    await tap(find.text('取消'));
    expect(fixture.state.startDate, start);
    await tap(find.byType(HyperToggleRow));
    await tap(find.text('下一步'));
    expect(find.byType(ExportOptionsScreen), findsOneWidget);
    expect(find.text('1 张发票 · 2 笔订单'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(fixture.state.canContinue, isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(fixture.state.hasRange, isFalse);
    final manual = fixture.container.read(exportProvider);
    expect(manual.allSelectedIds, {3});
    expect(manual.startDate, start);
    expect(manual.endDate, end);
    final day = DateTime(2026, 6, 11);
    await orders.setDateRange(day, day);
    await tester.pumpAndSettle();
    expect(find.text('2026/6/11'), findsOneWidget);
    await tap(find.text('检查关联'));
    expect(fixture.state.startDate, day);
    expect(fixture.state.endDate, day);
    await tap(find.byType(HyperToggleRow));
    expect(fixture.state.canContinue, isTrue);
    LedgerCoordinator.didChange();
    await tester.pumpAndSettle();
    expect(fixture.state.canContinue, isFalse);
    expect(
      tester.widget<HyperToggleRow>(find.byType(HyperToggleRow)).value,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏大字下跨年日期可读，筛选外数量和合计同屏，清日期仍保留勾选', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: [_order(1, '2026-05-01'), _order(2, '2025-12-31')],
      invoices: [_invoice(101, '2026-05-01'), _invoice(102, '2025-12-31')],
      invoiceIdsByOrder: const {
        1: {101},
        2: {102},
      },
      orderIdsByInvoice: const {
        101: {1},
        102: {2},
      },
    );
    await _openReimbursement(tester, fixture);
    await tester.tap(find.byKey(const ValueKey('reimbursement-order-1')));
    await tester.pumpAndSettle();
    await fixture.container
        .read(exportProvider.notifier)
        .setDateRange(DateTime(2025, 11, 30), DateTime(2026, 1, 12));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(480, 320);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await tester.pumpAndSettle();
    final outside = find.text('含日期范围外 1 笔');
    expect(outside.hitTestable(), findsOneWidget);
    final range = find.text('2025/11/30—2026/1/12');
    await tester.ensureVisible(range);
    await tester.pumpAndSettle();
    expect(outside.hitTestable(), findsOneWidget);
    expect(tester.widget<Text>(range).overflow, isNot(TextOverflow.ellipsis));
    expect(range.hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('清除日期筛选'));
    await tester.pumpAndSettle();
    expect(outside, findsNothing);
    expect(fixture.container.read(exportProvider).allSelectedIds, {1});
    expect(tester.takeException(), isNull);
  });

  for (final cancel in [false, true]) {
    testWidgets('同票联动期间点下一步，${cancel ? '切换依据后取消跳转' : '等待最后一次勾选且只跳一次'}', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      final fixture = _Fixture(
        orders: [for (var i = 1; i <= 3; i++) _order(i, '2026-07-10')],
        invoices: [_invoice(101, '2026-07-10'), _invoice(102, '2026-07-10')],
        invoiceIdsByOrder: const {
          1: {101},
          2: {102},
          3: {102},
        },
        orderIdsByInvoice: const {
          101: {1},
          102: {2, 3},
        },
      );
      final router = await _openReimbursement(tester, fixture);
      await tester.tap(find.byKey(const ValueKey('reimbursement-order-1')));
      await tester.pumpAndSettle();
      final gate = fixture.invoices.nextLinksGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('reimbursement-order-2')));
      await tester.pump();
      expect(fixture.invoices.nextLinksGate, isNull);
      await tester.tap(find.text('下一步'));
      await tester.pump();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.byType(ExportOptionsScreen), findsNothing);
      if (cancel) {
        await tester.tap(find.text('按发票导出'));
        await tester.pumpAndSettle();
      }
      gate.complete();
      await tester.pumpAndSettle();
      if (cancel) {
        expect(find.byType(ExportOptionsScreen), findsNothing);
        expect(
          find.byKey(const ValueKey('reimbursement-invoice-ledger')),
          findsOneWidget,
        );
      } else {
        expect(find.byType(ExportOptionsScreen), findsOneWidget);
        expect(find.text('2 张发票 · 3 笔订单'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.byType(ExportOptionsScreen), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('独立清单退出后丢弃尚未完成的查询', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture();
    final router = await _openReimbursement(tester, fixture);
    await tester.pumpAndSettle();
    final gate = fixture.orders.nextLoadGate = Completer<void>();
    unawaited(router.push<void>('/export/orders'));
    await _pumpRoute(tester);
    expect(fixture.orders.nextLoadGate, isNull);
    router.pop();
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ReimbursementPicker), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final invoices in [true, false]) {
    final kind = invoices ? '发票' : '订单';
    testWidgets('独立选择$kind可另看详情，完成选择或返回不污染主清单', (tester) async {
      _usePhoneViewport(tester);
      final fixture = _Fixture(
        orders: [_order(1, '2026-07-10'), _order(2, '2026-07-11')],
        invoices: [_invoice(101, '2026-07-10'), _invoice(102, '2026-07-11')],
        invoiceIdsByOrder: const {
          1: {101},
          2: {102},
        },
        orderIdsByInvoice: const {
          101: {1},
          102: {2},
        },
      );
      final router = await _openReimbursement(tester, fixture);
      if (invoices) {
        await tester.tap(find.text('按发票导出'));
        await tester.pumpAndSettle();
      }
      final first = invoices ? 101 : 1;
      final second = first + 1;
      final kindKey = invoices ? 'invoice' : 'order';
      Finder row(int id) => find.byKey(ValueKey('reimbursement-$kindKey-$id'));
      Set<int> selection(ProviderContainer scope) => invoices
          ? scope.read(invoiceExportProvider).selectedInvoiceIds
          : scope.read(exportProvider).allSelectedIds;
      await tester.tap(row(first));
      await tester.pumpAndSettle();
      expect(selection(fixture.container), {first});

      unawaited(router.push<void>('/export/${kindKey}s'));
      await tester.pumpAndSettle();
      final inner = ProviderScope.containerOf(
        tester.element(find.byType(ReimbursementScreen).last),
        listen: false,
      );
      expect(selection(inner), isEmpty);
      expect(
        find.byKey(const ValueKey('reimbursement-export-basis')),
        findsNothing,
      );
      final details = find.descendant(
        of: row(second),
        matching: find.byTooltip('查看$kind详情'),
      );
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/${kindKey}s/$second');
      expect(selection(inner), isEmpty);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(row(second));
      await tester.pumpAndSettle();
      expect(selection(inner), {second});
      expect(selection(fixture.container), {first});
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.byType(ExportOptionsScreen), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.byType(ReimbursementPicker), findsNothing);
      expect(selection(fixture.container), {first});
      expect(tester.takeException(), isNull);
    });

    testWidgets('$kind 刷新失败不冒用旧清单，重试保留有效选择，换账本后清空', (tester) async {
      _usePhoneViewport(tester);
      final fixture = _Fixture(
        orders: [_order(1, '2026-07-10')],
        invoices: [_invoice(101, '2026-07-10')],
        invoiceIdsByOrder: const {
          1: {101},
        },
        orderIdsByInvoice: const {
          101: {1},
        },
      );
      await _openReimbursement(tester, fixture);
      if (invoices) {
        await tester.tap(find.text('按发票导出'));
        await tester.pumpAndSettle();
      }
      final row = find.byKey(
        ValueKey(
          invoices ? 'reimbursement-invoice-101' : 'reimbursement-order-1',
        ),
      );
      final next = find.byKey(const ValueKey('reimbursement-export-next'));
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.widget<AppButton>(next).onPressed, isNotNull);
      Future<void> fail({bool clear = false}) async {
        if (invoices) {
          fixture.invoices.failNextLoad = true;
          await fixture.container
              .read(invoiceExportProvider.notifier)
              .loadAvailableInvoices(clearSelection: clear);
        } else {
          fixture.orders.failNextLoad = true;
          await fixture.container
              .read(exportProvider.notifier)
              .loadAvailableOrders(clearSelection: clear);
        }
        await tester.pumpAndSettle();
        expect(row, findsNothing);
        expect(find.text('$kind加载失败'), findsOneWidget);
        expect(find.textContaining('query-error-test'), findsNothing);
        expect(tester.widget<AppButton>(next).onPressed, isNull);
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
      }

      await fail();
      expect(tester.widget<AppButton>(next).onPressed, isNotNull);
      await fail(clear: true);
      expect(tester.widget<AppButton>(next).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('快速筛选在窄屏和横屏输入法上方保留数值、光标和确认键', (tester) async {
    _usePhoneViewport(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final answer = showDialog<int>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => const InvoiceAmountDialog(available: 16),
    );
    await tester.pumpAndSettle();
    final input = find.byType(EditableText);
    final state = tester.state<EditableTextState>(input);
    await tester.enterText(input, '2');
    for (final (size, keyboard) in const [
      (Size(320, 548), 284.0),
      (Size(640, 320), 214.0),
      (Size(480, 320), 218.0),
    ]) {
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(tester.state<EditableTextState>(input), same(state));
      expect(state.widget.controller.selection.baseOffset, 1);
      expect(state.widget.controller.text, '2');
      expect(state.widget.focusNode.hasFocus, isTrue);
      for (final item in [input, find.text('确定')]) {
        final rect = tester.getRect(item);
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard));
      }
      expect(tester.takeException(), isNull);
    }
    await tester.enterText(input, '');
    await tester.pumpAndSettle();
    expect(find.text('1–16 张'), findsOneWidget);
    expect(tester.getRect(find.text('1–16 张')).bottom, lessThanOrEqualTo(102));
    expect(tester.getRect(find.text('确定')).bottom, lessThanOrEqualTo(102));
    await tester.enterText(input, '2');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await answer, 2);
  });

  testWidgets('快速筛选保留无效输入，可直接改正，刷新后拦截过期的选择', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: [_order(1, '2026-07-10'), _order(2, '2026-07-09')],
      invoices: const [
        Invoice(id: 12, invoiceDate: '2026-07-09', totalAmount: 20),
        Invoice(id: 13, invoiceDate: '2026-07-10', totalAmount: 15),
      ],
      invoiceIdsByOrder: const {
        1: {12},
        2: {13},
      },
      orderIdsByInvoice: const {
        12: {1},
        13: {2},
      },
    );
    await _openReimbursement(tester, fixture);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('按发票导出');
    await tap('快速筛选');
    final input = find.byType(EditableText);
    for (final invalid in ['', '0', '-1', '1.2', '0x1', '3']) {
      await tester.enterText(input, invalid);
      await tap('确定');
      expect(find.text('请输入 1 至 2 的整数'), findsOneWidget);
      expect(tester.widget<EditableText>(input).controller.text, invalid);
      expect(
        fixture.container.read(invoiceExportProvider).selectedInvoiceIds,
        isEmpty,
      );
    }
    await tester.enterText(input, '1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(fixture.container.read(invoiceExportProvider).selectedInvoiceIds, {
      12,
    });
    expect(fixture.container.read(invoiceExportProvider).selectedOrderIds, {1});
    await tap('快速筛选');
    await tester.enterText(input, '2');
    fixture.container.read(ledgerDataRevisionProvider.notifier).markChanged();
    await tester.pumpAndSettle();
    await tap('确定');
    expect(
      fixture.container.read(invoiceExportProvider).selectedInvoiceIds,
      isEmpty,
    );
    expect(find.text('发票列表已变化，请重新筛选'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('矮横屏的合计不会盖住订单，分屏时合计可以随内容滚走', (tester) async {
    _usePhoneViewport(tester);
    tester.view.physicalSize = const Size(640, 320);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
    tester.platformDispatcher.textScaleFactorTestValue = 1.85;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final fixture = _Fixture(
      orders: [_order(1, '2026-07-10'), _order(2, '2026-07-09')],
      invoices: [_invoice(101, '2026-07-10')],
      invoiceIdsByOrder: const {
        1: {101},
        2: {101},
      },
      orderIdsByInvoice: const {
        101: {1, 2},
      },
    );
    await _openReimbursement(tester, fixture);
    await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('reimbursement-export-next'));
    final first = find.byKey(const ValueKey('reimbursement-order-1'));
    final last = find.byKey(const ValueKey('reimbursement-order-2'));
    expect(tester.getTopRight(next).dx, lessThan(tester.getTopLeft(first).dx));
    expect(find.text('按订单导出').hitTestable(), findsOneWidget);
    expect(find.text('按发票导出').hitTestable(), findsOneWidget);
    Future<void> reveal(Finder row) async {
      final viewport = find.byKey(
        const PageStorageKey('reimbursement-order-scroll'),
      );
      for (var i = 0; i < 6 && row.evaluate().isEmpty; i++) {
        await tester.dragFrom(
          tester.getTopLeft(viewport) + const Offset(200, 120),
          const Offset(0, -105),
        );
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final target = tester.getTopLeft(row) + const Offset(25, 26);
      expect(
        target.dy,
        lessThan(tester.getTopLeft(find.byType(GlassNavigationBar)).dy),
      );
      await tester.tapAt(target);
      await tester.pumpAndSettle();
    }

    await reveal(first);
    expect(fixture.container.read(exportProvider).totalSelectedCount, 2);
    tester.view.physicalSize = const Size(480, 320);
    await tester.pumpAndSettle();
    await reveal(last);
    expect(tester.getTopRight(next).dx, lessThan(tester.getTopLeft(last).dx));
    expect(fixture.container.read(exportProvider).totalSelectedCount, 0);
    await reveal(last);
    expect(next.hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(400, 320);
    await tester.pumpAndSettle();
    await reveal(last);
    expect(next.hitTestable(), findsNothing);
    expect(fixture.container.read(exportProvider).totalSelectedCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('低高度与窄屏大字下可选中首笔订单、切换依据并清空选择', (tester) async {
    _usePhoneViewport(tester);
    tester.view.physicalSize = const Size(800, 360);
    final fixture = _Fixture(
      orders: [_order(1, '2026-07-10')],
      invoices: [_invoice(101, '2026-07-10')],
      invoiceIdsByOrder: const {
        1: {101},
      },
      orderIdsByInvoice: const {
        101: {1},
      },
    );
    await _openReimbursement(tester, fixture);
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('reimbursement-order-1'));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(fixture.container.read(exportProvider).totalSelectedCount, 1);
    final clear = find.byKey(const ValueKey('clear-reimbursement-selection'));
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    expect(clear.hitTestable(), findsOneWidget);

    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(fixture.container.read(exportProvider).totalSelectedCount, 0);
    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 张'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('报销页直接切换导出方式，导出记录覆盖主导航且返回保留导出方式', (tester) async {
    _usePhoneViewport(tester);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPadding);
    await _openReimbursement(tester, _Fixture());
    await tester.pumpAndSettle();

    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();
    expect(find.text('添加发票'), findsOneWidget);

    await tester.tap(find.byTooltip('导出记录'));
    await tester.pumpAndSettle();
    expect(find.text('报销材料'), findsOneWidget);
    expect(find.byType(GlassNavigationBar), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(GlassNavigationBar), findsOneWidget);
    expect(find.text('添加发票'), findsOneWidget);
  });

  testWidgets('报销空列表可直接进入对应手动表单，返回后仍在原导出依据', (tester) async {
    _usePhoneViewport(tester);
    final router = await _openReimbursement(tester, _Fixture());
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加订单'));
    await _pumpRoute(tester);
    expect(find.byType(OrderEditScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('按订单导出'), findsOneWidget);

    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加发票'));
    await _pumpRoute(tester);
    expect(find.byType(InvoiceEditScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('按发票导出'), findsOneWidget);
  });

  testWidgets('报销日期范围无记录时可以恢复全部日期且保留原选择', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: [_order(1, '2026-07-12')],
      invoices: [_invoice(101, '2026-07-13')],
      invoiceIdsByOrder: const {
        1: {101},
      },
      orderIdsByInvoice: const {
        101: {1},
      },
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementScreen()),
    );
    await tester.pumpAndSettle();
    final start = DateTime(2026, 5, 1);
    final end = DateTime(2026, 5, 31);

    final orders = fixture.container.read(exportProvider.notifier);
    await orders.toggleSelection(1);
    await orders.setDateRange(start, end);
    await tester.pumpAndSettle();
    expect(find.text('所选日期内无订单'), findsOneWidget);
    expect(find.text('添加订单'), findsNothing);
    await tester.tap(find.text('查看全部日期'));
    await tester.pumpAndSettle();
    expect(fixture.container.read(exportProvider).hasDateRange, isFalse);
    expect(fixture.container.read(exportProvider).isSelected(1), isTrue);
    expect(find.byKey(const ValueKey('reimbursement-order-1')), findsOneWidget);

    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();
    final invoices = fixture.container.read(invoiceExportProvider.notifier);
    invoices.toggleSelection(101);
    await invoices.setDateRange(start, end);
    await tester.pumpAndSettle();
    expect(find.text('所选日期内无发票'), findsOneWidget);
    expect(find.text('添加发票'), findsNothing);
    tester.view.physicalSize = const Size(480, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(find.text('查看全部日期').hitTestable(), findsOneWidget);
    expect(find.text('所选日期内无发票').hitTestable(), findsOneWidget);
    expect(find.text('含日期范围外 1 张').hitTestable(), findsOneWidget);
    expect(find.text('下一步').hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.text('下一步')).right,
      lessThan(tester.getRect(find.text('查看全部日期')).left),
    );
    await tester.tap(find.text('查看全部日期'));
    await tester.pumpAndSettle();
    final state = fixture.container.read(invoiceExportProvider);
    expect(state.hasDateRange, isFalse);
    expect(state.selectedInvoiceIds, {101});
    expect(
      find.byKey(const ValueKey('reimbursement-invoice-101')),
      findsOneWidget,
    );
  });

  testWidgets('仅数据写入修订会自动重载已初始化的报销依据', (tester) async {
    _usePhoneViewport(tester);
    final sourceOrders = <Order>[_order(1, '2026-07-12')];
    final sourceInvoices = <Invoice>[_invoice(101, '2026-07-13')];
    final invoiceIdsByOrder = <int, Set<int>>{
      1: <int>{101},
    };
    final orderIdsByInvoice = <int, Set<int>>{
      101: <int>{1},
    };
    final fixture = _Fixture(
      orders: sourceOrders,
      invoices: sourceInvoices,
      invoiceIdsByOrder: invoiceIdsByOrder,
      orderIdsByInvoice: orderIdsByInvoice,
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementScreen()),
    );
    await tester.pumpAndSettle();

    final rangeStart = DateTime(2026, 7, 1);
    final rangeEnd = DateTime(2026, 7, 31);
    final orderExportNotifier = fixture.container.read(exportProvider.notifier);
    await orderExportNotifier.setDateRange(rangeStart, rangeEnd);
    await orderExportNotifier.toggleSelection(1);
    expect(fixture.container.read(exportProvider).totalSelectedCount, 1);
    expect(
      fixture.container.read(invoiceExportProvider).isInitialized,
      isFalse,
    );

    sourceOrders.add(_order(2, '2026-07-11'));
    invoiceIdsByOrder[2] = <int>{101};
    orderIdsByInvoice[101]!.add(2);
    await fixture.container
        .read(orderProvider.notifier)
        .loadOrders(refresh: true);
    await tester.pumpAndSettle();

    var orderExportState = fixture.container.read(exportProvider);
    expect(
      orderExportState.availableOrders.map((order) => order.id),
      isNot(contains(2)),
      reason: '普通读取、筛选或搜索不应清空并重载报销选择',
    );
    expect(orderExportState.totalSelectedCount, 1);
    final automaticReloadGate = Completer<void>();
    fixture.orders.nextLoadGate = automaticReloadGate;
    fixture.container.read(ledgerDataRevisionProvider.notifier).markChanged();
    await tester.pump();
    expect(fixture.container.read(exportProvider).isLoading, isTrue);

    await tester.tap(
      find.byKey(const ValueKey('reimbursement-order-1')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(
      fixture.container.read(exportProvider).totalSelectedCount,
      1,
      reason: '自动重载期间旧账页不得接受新的选择操作',
    );

    automaticReloadGate.complete();
    await tester.pumpAndSettle();

    orderExportState = fixture.container.read(exportProvider);
    expect(
      orderExportState.availableOrders.map((order) => order.id),
      containsAll(<int>[1, 2]),
    );
    expect(orderExportState.startDate, rangeStart);
    expect(orderExportState.endDate, rangeEnd);
    expect(orderExportState.totalSelectedCount, 0);
    expect(
      fixture.container.read(invoiceExportProvider).isInitialized,
      isFalse,
      reason: '尚未打开的导出依据不应被主数据刷新提前初始化',
    );

    await tester.tap(find.text('按发票导出'));
    await tester.pumpAndSettle();

    final invoiceExportNotifier = fixture.container.read(
      invoiceExportProvider.notifier,
    );
    await invoiceExportNotifier.setDateRange(rangeStart, rangeEnd);
    invoiceExportNotifier.toggleSelection(101);
    await orderExportNotifier.toggleSelection(1);
    expect(fixture.container.read(exportProvider).totalSelectedCount, 2);
    expect(
      fixture.container.read(invoiceExportProvider).selectedInvoiceIds,
      <int>{101},
    );

    sourceOrders.add(_order(3, '2026-07-10'));
    sourceInvoices.add(_invoice(102, '2026-07-10'));
    invoiceIdsByOrder[3] = <int>{102};
    orderIdsByInvoice[102] = <int>{3};
    await fixture.container
        .read(invoiceProvider.notifier)
        .loadInvoices(refresh: true);
    await tester.pumpAndSettle();

    orderExportState = fixture.container.read(exportProvider);
    var invoiceExportState = fixture.container.read(invoiceExportProvider);
    expect(
      orderExportState.availableOrders.map((order) => order.id),
      isNot(contains(3)),
    );
    expect(
      invoiceExportState.availableInvoices.map((invoice) => invoice.id),
      isNot(contains(102)),
    );
    expect(orderExportState.totalSelectedCount, 2);
    expect(invoiceExportState.selectedInvoiceIds, <int>{101});

    fixture.container.read(ledgerDataRevisionProvider.notifier).markChanged();
    await tester.pumpAndSettle();

    orderExportState = fixture.container.read(exportProvider);
    invoiceExportState = fixture.container.read(invoiceExportProvider);
    expect(
      orderExportState.availableOrders.map((order) => order.id),
      containsAll(<int>[1, 2, 3]),
      reason: '任一主数据刷新都应重载所有已经初始化的报销依据',
    );
    expect(
      invoiceExportState.availableInvoices.map((invoice) => invoice.id),
      containsAll(<int>[101, 102]),
    );
    expect(orderExportState.startDate, rangeStart);
    expect(orderExportState.endDate, rangeEnd);
    expect(invoiceExportState.startDate, rangeStart);
    expect(invoiceExportState.endDate, rangeEnd);
    expect(orderExportState.totalSelectedCount, 0);
    expect(invoiceExportState.selectedInvoiceIds, isEmpty);
    expect(invoiceExportState.selectedOrderIds, isEmpty);
  });

  for (final entry in ['待关联发票订单', '单独导出用餐证明']) {
    testWidgets('检查关联跳转$entry只查询本期，清除日期不改变报销范围', (tester) async {
      _usePhoneViewport(tester);
      final fixture = _Fixture(
        orders: [_order(1, '2026-04-08'), _order(2, '2026-05-01')],
      );
      final start = DateTime(2026, 4, 1), end = DateTime(2026, 4, 30);
      await fixture.notifier.initializeRange(start, end);
      final router = await _openReimbursement(tester, fixture);
      router.go('/export/check');
      await _pumpRoute(tester);
      await tester.tap(find.text(entry));
      await _pumpRoute(tester);
      (DateTime?, DateTime?)? currentRange() => entry == '待关联发票订单'
          ? fixture.orders.shopRange
          : fixture.orders.proofRange;
      expect(currentRange(), (start, end));
      await tester.tap(find.byTooltip('清除日期筛选'));
      await _pumpRoute(tester);
      expect(currentRange(), (null, null));
      router.pop();
      await _pumpRoute(tester);
      expect((fixture.state.startDate, fixture.state.endDate), (start, end));
      expect(find.text('1 笔订单未关联发票'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('未关联订单会在关联检查页阻断继续', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(orders: <Order>[_order(1, '2026-04-08')]);
    addTearDown(fixture.dispose);
    await fixture.notifier.initializeRange(
      DateTime(2026, 4, 1),
      DateTime(2026, 4, 30),
    );

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementCheckScreen()),
    );
    await tester.pump();

    expect(find.text('1 笔订单未关联发票'), findsOneWidget);
    expect(find.byTooltip('重新检查'), findsOneWidget);
    expect(find.text('待关联发票订单'), findsOneWidget);
    expect(find.text('单独导出用餐证明'), findsOneWidget);
    final button = tester.widget<AppButton>(
      find.byKey(const ValueKey('continue_reimbursement_build')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('范围内没有订单时不显示底部处理提示', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.notifier.initializeRange(
      DateTime(2026, 4, 1),
      DateTime(2026, 4, 30),
    );

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementCheckScreen()),
    );
    await tester.pump();

    expect(find.text('范围内没有订单'), findsOneWidget);
    await tester.tap(find.text('重新选择日期'));
    await tester.pumpAndSettle();
    expect(find.text('选择日期范围'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('范围内没有订单'), findsOneWidget);
    expect(find.text('单独导出用餐证明'), findsNothing);
    expect(find.text('包含范围外关联订单'), findsNothing);
    expect(find.text('默认导出用餐证明、发票和用餐明细。'), findsNothing);
  });

  testWidgets('检查失败时隐藏原始错误和底部处理提示', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.notifier.initializeRange(
      DateTime(2026, 4, 30),
      DateTime(2026, 4, 1),
    );

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementCheckScreen()),
    );
    await tester.pump();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('开始日期不能晚于结束日期'), findsNothing);
    expect(find.text('¥0.00'), findsNothing);
    expect(find.text('重新选择日期'), findsOneWidget);
    expect(find.text('单独导出用餐证明'), findsNothing);
    expect(find.text('包含范围外关联订单'), findsNothing);
    expect(find.text('默认导出用餐证明、发票和用餐明细。'), findsNothing);
  });

  testWidgets('范围外订单须确认后才可继续，并说明默认导出内容', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: <Order>[_order(1, '2026-04-08'), _order(3, '2026-03-30')],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 3},
      },
    );
    addTearDown(fixture.dispose);
    await fixture.notifier.initializeRange(
      DateTime(2026, 4, 1),
      DateTime(2026, 4, 30),
    );

    await tester.pumpWidget(
      _screenApp(fixture.container, const ReimbursementCheckScreen()),
    );
    await tester.pump();

    expect(find.text('范围外关联订单 1 笔'), findsOneWidget);
    expect(find.text('包含范围外关联订单'), findsOneWidget);
    expect(find.textContaining('日期范围保持不变'), findsOneWidget);
    await tester.tap(find.text('范围外关联订单 1 笔'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-03-30'), findsOneWidget);
    expect(fixture.state.closureAccepted, isFalse);
    await tester.tap(find.text('范围外关联订单 1 笔'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AppButton>(
            find.byKey(const ValueKey('continue_reimbursement_build')),
          )
          .onPressed,
      isNull,
    );

    final confirmation = find.byType(HyperToggleRow);
    await tester.ensureVisible(confirmation);
    await tester.pump();
    await tester.tap(confirmation);
    await tester.pump();

    expect(fixture.state.closureAccepted, isTrue);
    expect(find.text('下一步'), findsOneWidget);
    expect(
      tester
          .widget<AppButton>(
            find.byKey(const ValueKey('continue_reimbursement_build')),
          )
          .onPressed,
      isNotNull,
    );
    expect(find.text('默认导出用餐证明、发票和用餐明细。'), findsOneWidget);
    expect(find.text('¥40.00'), findsOneWidget);
    expect(find.text('范围内 1 笔 · ¥10.00'), findsOneWidget);
    expect(find.text('范围外 1 笔实付'), findsOneWidget);
    expect(find.text('2 笔订单 · 1 张发票'), findsOneWidget);
    await tester.tap(find.text('范围外关联订单 1 笔'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-03-30'), findsOneWidget);
    tester.view.physicalSize = const Size(480, 320);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    for (final label in [
      '¥40.00',
      '范围内 1 笔 · ¥10.00',
      '2 笔订单 · 1 张发票',
      '下一步',
    ]) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(find.textContaining('2026-03-30'), findsOneWidget);
    await tester.ensureVisible(confirmation);
    await tester.pumpAndSettle();
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    expect(find.text('¥40.00'), findsNothing);
    expect(find.text('¥10.00').hitTestable(), findsOneWidget);
    expect(find.text('1 笔订单 · 1 张发票'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('材料选项默认全开并读取报销关系闭包', (tester) async {
    _usePhoneViewport(tester);
    final fixture = _Fixture(
      orders: <Order>[
        _order(1, '2026-06-10'),
        _order(2, '2026-06-11'),
        _order(3, '2026-05-31'),
      ],
      invoiceIdsByOrder: const <int, Set<int>>{
        1: <int>{101},
        2: <int>{102},
      },
      orderIdsByInvoice: const <int, Set<int>>{
        101: <int>{1, 3},
        102: <int>{2},
      },
    );
    addTearDown(fixture.dispose);
    await fixture.notifier.initializeRange(
      DateTime(2026, 6, 1),
      DateTime(2026, 6, 30),
    );

    await tester.pumpWidget(
      _screenApp(fixture.container, const ExportOptionsScreen()),
    );
    await tester.pump();

    expect(find.text('2 张发票 · 3 笔订单'), findsOneWidget);
    expect(find.text('核对关联'), findsOneWidget);
    expect(find.text('用餐证明'), findsOneWidget);
    expect(find.text('发票'), findsOneWidget);
    expect(find.text('用餐明细'), findsOneWidget);

    final exportTypeCheckboxes = tester
        .widgetList<HyperCheck>(find.byType(HyperCheck))
        .toList(growable: false);
    expect(exportTypeCheckboxes, hasLength(3));
    expect(
      exportTypeCheckboxes.every((checkbox) => checkbox.value == true),
      isTrue,
    );
  });
}

Future<GoRouter> _openReimbursement(
  WidgetTester tester,
  _Fixture fixture,
) async {
  final router = fixture.container.read(routerProvider);

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    router.dispose();
    fixture.dispose();
  });

  router.go('/export');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: fixture.container,
      child: MaterialApp.router(
        theme: AppTheme.lightTheme,
        routerConfig: router,
      ),
    ),
  );
  await _pumpRoute(tester);
  return router;
}

Future<void> _pumpRoute(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Widget _screenApp(ProviderContainer container, Widget screen) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(theme: AppTheme.lightTheme, home: screen),
  );
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Order _order(int id, String date) {
  return Order(
    id: id,
    orderDate: date,
    amount: id * 10,
    shopName: '店铺$id',
    createdAt: '${date}T12:00:00',
    updatedAt: '${date}T12:00:00',
  );
}

Invoice _invoice(int id, String date) {
  return Invoice(
    id: id,
    invoiceDate: date,
    totalAmount: id.toDouble(),
    sellerName: '开票方$id',
    invoiceNumber: 'INV-$id',
    createdAt: '${date}T12:00:00',
    updatedAt: '${date}T12:00:00',
  );
}

class _Fixture {
  _Fixture({
    List<Order> orders = const <Order>[],
    List<Invoice> invoices = const <Invoice>[],
    Map<int, Set<int>> invoiceIdsByOrder = const <int, Set<int>>{},
    Map<int, Set<int>> orderIdsByInvoice = const <int, Set<int>>{},
  }) : orders = _FakeOrderRepository(
         orders: orders,
         invoiceIdsByOrder: invoiceIdsByOrder,
       ),
       invoices = _FakeInvoiceRepository(
         invoices: invoices,
         orderIdsByInvoice: orderIdsByInvoice,
       ) {
    container = ProviderContainer(
      overrides: [
        orderRepositoryProvider.overrideWithValue(this.orders),
        invoiceRepositoryProvider.overrideWithValue(this.invoices),
      ],
    );
  }

  final _FakeOrderRepository orders;
  final _FakeInvoiceRepository invoices;
  late final ProviderContainer container;

  ReimbursementNotifier get notifier =>
      container.read(reimbursementProvider.notifier);

  ReimbursementState get state => container.read(reimbursementProvider);

  void dispose() => container.dispose();
}

class _FakeOrderRepository extends OrderRepository {
  _FakeOrderRepository({required this.orders, required this.invoiceIdsByOrder});

  final List<Order> orders;
  final Map<int, Set<int>> invoiceIdsByOrder;
  Completer<void>? nextLoadGate;
  bool failNextLoad = false;

  @override
  Future<List<Order>> getAll({int? limit, int? offset}) async {
    await _waitForNextLoad();
    if (failNextLoad) {
      failNextLoad = false;
      throw StateError('query-error-test');
    }
    return orders;
  }

  @override
  Future<Order?> getById(int id) async =>
      orders.where((o) => o.id == id).firstOrNull;

  @override
  Future<int> getCount() async => orders.length;

  @override
  Future<List<Order>> getRecentlyCreated({int limit = 10}) async =>
      orders.take(limit).toList(growable: false);

  @override
  Future<List<Order>> getByDateRange(DateTime start, DateTime end) async {
    await _waitForNextLoad();
    return orders
        .where((order) {
          final date = DateTime.tryParse(order.orderDate ?? '');
          return date != null && !date.isBefore(start) && !date.isAfter(end);
        })
        .toList(growable: false);
  }

  Future<void> _waitForNextLoad() async {
    final gate = nextLoadGate;
    nextLoadGate = null;
    if (gate != null) await gate.future;
  }

  @override
  Future<List<Order>> getByIds(List<int> ids) async {
    final idSet = ids.toSet();
    return orders
        .where((order) => idSet.contains(order.id))
        .toList(growable: false);
  }

  @override
  Future<Map<int, Set<int>>> getInvoiceIdsForOrders(List<int> orderIds) async {
    return <int, Set<int>>{
      for (final orderId in orderIds)
        orderId: Set<int>.of(invoiceIdsByOrder[orderId] ?? const <int>{}),
    };
  }

  @override
  Future<Map<int, int>> getInvoiceCountsForOrders(List<int> orderIds) async {
    return <int, int>{
      for (final orderId in orderIds)
        orderId: invoiceIdsByOrder[orderId]?.length ?? 0,
    };
  }

  (DateTime?, DateTime?)? shopRange;
  (DateTime?, DateTime?)? proofRange;

  @override
  Future<List<UninvoicedShopSummary>> getUninvoicedShopSummaries({
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    shopRange = (startDate, endDate);
    return const [];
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
  }) async {
    proofRange = (startDate, endDate);
    if (startDate != null && endDate != null) {
      return getByDateRange(startDate, endDate);
    }
    return orders;
  }
}

class _FakeInvoiceRepository extends InvoiceRepository {
  _FakeInvoiceRepository({
    required this.invoices,
    required this.orderIdsByInvoice,
  });

  final List<Invoice> invoices;
  final Map<int, Set<int>> orderIdsByInvoice;
  Completer<void>? nextLinksGate;

  bool failNextLoad = false;
  @override
  Future<List<Invoice>> getAll({int? limit, int? offset}) async {
    if (failNextLoad) {
      failNextLoad = false;
      throw StateError('query-error-test');
    }
    return invoices;
  }

  @override
  Future<List<Invoice>> getByIds(List<int> ids) async =>
      invoices.where((invoice) => ids.contains(invoice.id)).toList();

  @override
  Future<Invoice?> getById(int id) async {
    for (final invoice in invoices) {
      if (invoice.id == id) return invoice;
    }
    return null;
  }

  @override
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) async =>
      orderIdsByInvoice[invoiceId]?.toList() ?? [];

  @override
  Future<List<Invoice>> getByOrderId(
    int orderId, {
    int? limit,
    int? offset,
  }) async => invoices
      .where(
        (invoice) => orderIdsByInvoice[invoice.id]?.contains(orderId) ?? false,
      )
      .toList();

  @override
  Future<int> getCount() async => invoices.length;

  @override
  Future<List<Invoice>> getRecentlyCreated({int limit = 10}) async =>
      invoices.take(limit).toList(growable: false);

  @override
  Future<List<Invoice>> getByDateRange(DateTime start, DateTime end) async {
    return invoices
        .where((invoice) {
          final date = DateTime.tryParse(invoice.invoiceDate ?? '');
          return date != null && !date.isBefore(start) && !date.isAfter(end);
        })
        .toList(growable: false);
  }

  @override
  Future<Map<int, Set<int>>> getOrderIdsForInvoices(
    List<int> invoiceIds,
  ) async {
    final gate = nextLinksGate;
    nextLinksGate = null;
    if (gate != null) await gate.future;
    return <int, Set<int>>{
      for (final invoiceId in invoiceIds)
        invoiceId: Set<int>.of(orderIdsByInvoice[invoiceId] ?? const <int>{}),
    };
  }

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async {
    return <int, int>{
      for (final invoiceId in invoiceIds)
        invoiceId: orderIdsByInvoice[invoiceId]?.length ?? 0,
    };
  }
}
