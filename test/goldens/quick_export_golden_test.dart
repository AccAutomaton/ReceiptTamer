import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/invoice_quick_select_screen.dart';
import 'package:receipt_tamer/presentation/screens/export/meal_proof_order_select_screen.dart';

import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';

import 'fixtures/ledger_visual_fixtures.dart';
import 'harness/ledger_golden_harness.dart';

class _Invoices extends LedgerFixtureInvoiceRepository {
  _Invoices()
    : super(
        items: [
          for (var i = 1; i <= 12; i++)
            Invoice(
              id: i,
              sellerName: i == 1 ? '山野餐饮管理有限公司（城南分公司）' : '云帆餐饮第 $i 分店',
              invoiceNumber: '2026070900000000${1300 + i}',
              totalAmount: 12.50 + i,
              invoiceDate: '2026-07-09',
              createdAt: '2026-07-09T12:00:00',
            ),
        ],
      );

  @override
  Future<List<Invoice>> getByIds(List<int> ids) async =>
      items.where((item) => ids.contains(item.id)).toList();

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
  }) async => items
      .where(
        (item) => hasLinkedOrder == null || item.id!.isOdd == hasLinkedOrder,
      )
      .toList();

  @override
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) async =>
      {for (final id in invoiceIds) id: id.isOdd ? 2 : 0};
}

class _Orders extends LedgerFixtureOrderRepository {
  _Orders() : super(items: [...LedgerVisualFixtures.orders]);

  bool fail = false;
  @override
  Future<List<Order>> getByIds(List<int> ids) async =>
      items.where((item) => ids.contains(item.id)).toList();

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
    if (fail) throw StateError('数据库暂不可用');
    return items
        .where((item) => hasInvoice == null || item.hasInvoice == hasInvoice)
        .where((item) => keyword == null || item.shopName.contains(keyword))
        .toList();
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget page,
  LedgerGoldenVariant variant, {
  _Orders? orders,
  _Invoices? invoices,
}) async {
  addTearDown(tester.resetLedgerGoldenView);
  await tester.pumpLedgerGolden(
    variant: variant,
    child: ProviderScope(
      overrides: [
        invoiceRepositoryProvider.overrideWithValue(invoices ?? _Invoices()),
        orderRepositoryProvider.overrideWithValue(orders ?? _Orders()),
      ],
      child: Builder(
        builder: (context) =>
            AppTypography.applyUiTextSize(context: context, child: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadLedgerGoldenFonts);

  testWidgets('搜索订单显示日期范围总数，数据库失败可重试而不会显示虚假空列表', (tester) async {
    final orders = _Orders();
    await _pump(
      tester,
      const MealProofOrderSelectScreen(),
      LedgerGoldenVariants.androidRegularLight,
      orders: orders,
    );
    final search = find.byType(MiuixTextField);
    await tester.enterText(search, '青禾');
    await tester.pumpAndSettle();
    expect(find.text('当前 1 / 共 3 笔'), findsOneWidget);
    orders.fail = true;
    await tester.enterText(search, '云帆');
    await tester.pumpAndSettle();
    expect(find.text('订单加载失败'), findsOneWidget);
    expect(find.text('没有找到符合条件的订单'), findsNothing);
    orders.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('云帆便当'), findsOneWidget);
  });

  for (final invoice in [true, false]) {
    testWidgets('快捷导出${invoice ? '发票' : '用餐证明'}同步筛选外金额、删除和整库恢复', (
      tester,
    ) async {
      final invoices = _Invoices();
      final orders = _Orders();
      await _pump(
        tester,
        invoice
            ? const InvoiceQuickSelectScreen()
            : const MealProofOrderSelectScreen(),
        LedgerGoldenVariants.androidRegularLight,
        invoices: invoices,
        orders: orders,
      );
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(invoice ? '未关联订单' : '无发票').first);
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '筛选外 6 张' : '筛选外 2 笔'), findsOneWidget);
      expect(find.text(invoice ? '合计 ¥228.00' : '合计 ¥154.64'), findsOneWidget);
      if (invoice) {
        invoices.items[0] = invoices.items.first.copyWith(totalAmount: 33.50);
      } else {
        orders.items[1] = orders.items[1].copyWith(amount: 105.84);
      }
      LedgerCoordinator.didChange();
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '合计 ¥248.00' : '合计 ¥174.64'), findsOneWidget);
      if (invoice) {
        invoices.items.removeAt(0);
      } else {
        orders.items.removeAt(1);
      }
      LedgerCoordinator.didChange();
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '合计 ¥214.50' : '合计 ¥68.80'), findsOneWidget);
      expect(find.text(invoice ? '筛选外 5 张' : '筛选外 1 笔'), findsOneWidget);
      LedgerCoordinator.didRestore();
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '已选 0 张' : '已选 0 笔'), findsOneWidget);
      expect(find.textContaining('筛选外'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('核对过程中账本改动，失效的清单失去详情和勾选操作', (tester) async {
    await _pump(
      tester,
      const InvoiceQuickSelectScreen(),
      LedgerGoldenVariants.androidRegularLight,
    );
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已选 12 张'));
    await tester.pumpAndSettle();
    expect(find.text('已选发票 12 张').hitTestable(), findsOneWidget);
    LedgerCoordinator.didChange();
    await tester.pumpAndSettle();
    expect(find.text('已选发票 12 张'), findsNothing);
    await tester.tap(find.text('账本已更新，重新核对'));
    await tester.pumpAndSettle();
    expect(find.text('已选 12 张').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('快捷导出发票遇到缺件可以核对单据，取消后保留选择', (tester) async {
    await _pump(
      tester,
      const InvoiceQuickSelectScreen(),
      LedgerGoldenVariants.androidRegularLight,
    );
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    final export = find.text('导出发票');
    await tester.tap(export);
    await tester.pumpAndSettle();
    final title = find.text('12 张发票附件缺失或损坏');
    expect(title.hitTestable(), findsOneWidget);
    expect(find.textContaining('¥13.50 · '), findsOneWidget);
    expect(find.textContaining('\n20260709000000001302'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(find.text('已选 12 张'), findsOneWidget);
    expect(export.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final invoice in [true, false]) {
    testWidgets('小横屏大字${invoice ? '发票' : '用餐证明'}筛选、备注和首笔单据同时可用', (
      tester,
    ) async {
      const variant = LedgerGoldenVariant(
        id: 'android_landscape',
        size: Size(480, 320),
        brightness: Brightness.dark,
        textScale: 2,
      );
      await _pump(
        tester,
        invoice
            ? const InvoiceQuickSelectScreen()
            : const MealProofOrderSelectScreen(),
        variant,
      );
      addTearDown(tester.view.resetViewInsets);
      final search = find.byType(MiuixTextField);
      final title = invoice ? '发票' : '用餐证明';
      final detail = find.byTooltip(invoice ? '查看发票详情' : '查看订单详情').first;
      expect(detail.hitTestable(), findsOneWidget);
      expect(
        tester.getCenter(detail).dx,
        greaterThan(tester.getTopRight(search).dx),
      );
      expect(find.text('添加备注').hitTestable(), findsOneWidget);
      expect(find.text('导出$title').hitTestable(), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '已选 12 张' : '已选 3 笔'), findsOneWidget);
      await tester.tap(find.text(invoice ? '未关联' : '无发票').first);
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '筛选外 6 张' : '筛选外 2 笔'), findsOneWidget);
      expect(find.text('导出$title').hitTestable(), findsOneWidget);
      await tester.tap(find.text(invoice ? '筛选外 6 张' : '筛选外 2 笔'));
      await tester.pumpAndSettle();
      expect(find.text('筛选外').first, findsOneWidget);
      expect(
        find.text(invoice ? '已选发票 12 张' : '已选订单 3 笔').hitTestable(),
        findsOneWidget,
      );
      final hidden = find.text(invoice ? '¥13.50' : '¥85.84').last;
      await tester.tap(hidden);
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '已选发票 11 张' : '已选订单 2 笔'), findsOneWidget);
      await tester.tap(hidden);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      expect(find.text(invoice ? '筛选外 6 张' : '筛选外 2 笔'), findsOneWidget);
      await tester.tap(find.text('添加备注'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 214);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '差旅午餐');
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('编辑备注'), findsOneWidget);
      expect(find.text('差旅午餐'), findsOneWidget);
      await tester.tap(find.byTooltip('清空选择'));
      await tester.pumpAndSettle();
      await tester.tap(search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 214);
      await tester.pumpAndSettle();
      await tester.enterText(search, '第 10 分店');
      await tester.pumpAndSettle();
      expect(find.byTooltip('清除搜索').hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(search).dy, lessThanOrEqualTo(106));
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('快捷发票导出在关联筛选后保留隐藏选择、合计与时间标注', (tester) async {
    final variant = LedgerGoldenVariants.androidRegularLight;
    await _pump(tester, const InvoiceQuickSelectScreen(), variant);
    AppButton export() =>
        tester.widget<AppButton>(find.widgetWithText(AppButton, '导出发票'));
    expect(export().onPressed, isNull);
    await tester.tap(find.text('山野餐饮管理有限公司（城南分公司）'));
    await tester.tap(find.text('标注订单时间'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 张'), findsOneWidget);
    expect(export().onPressed, isNotNull);
    expect(find.text('合计 ¥13.50'), findsOneWidget);
    await expectLater(
      find.byKey(ledgerGoldenBoundaryKey),
      matchesGoldenFile('baselines/quick-invoices-${variant.fileStem}.png'),
    );
    await tester.tap(find.text('未关联订单').first);
    await tester.pumpAndSettle();
    expect(find.text('筛选外 1 张'), findsOneWidget);
    expect(find.text('合计 ¥13.50'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 7 张'), findsOneWidget);
    await tester.tap(find.text('反选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 张'), findsOneWidget);
    await tester.tap(find.byTooltip('清空选择'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 张'), findsOneWidget);
    expect(export().onPressed, isNull);
    final scroll = find.byType(CustomScrollView);
    await tester.drag(scroll, const Offset(0, -1000));
    await tester.pumpAndSettle();
    final last = find.text('云帆餐饮第 12 分店');
    expect(last.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(last).dy,
      lessThan(tester.getTopLeft(find.text('标注订单时间')).dy),
    );
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.text('合计 ¥24.50'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('键盘弹出时可搜索、清除并回到关联筛选，时间标注保持不变', (tester) async {
    const variant = LedgerGoldenVariant(
      id: 'android_compact',
      size: Size(360, 720),
      brightness: Brightness.light,
      textScale: 1.3,
    );
    await _pump(tester, const InvoiceQuickSelectScreen(), variant);
    await tester.tap(find.text('标注订单时间'));
    await tester.pumpAndSettle();

    final search = find.byType(MiuixTextField);
    await tester.tap(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(search, '第 10 分店');
    await tester.pumpAndSettle();
    expect(find.text('云帆餐饮第 10 分店'), findsOneWidget);
    expect(find.text('云帆餐饮第 2 分店'), findsNothing);
    await tester.enterText(search, '不存在的记录');
    await tester.pumpAndSettle();
    expect(find.text('没有找到符合条件的发票'), findsOneWidget);
    expect(find.text('清除筛选').hitTestable(), findsOneWidget);
    expect(find.text('标注订单时间').hitTestable(), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('没有找到符合条件的发票'), findsNothing);
    await tester.enterText(search, '第 10 分店');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.text('已关联订单').first);
    await tester.pumpAndSettle();
    expect(find.text('当前 6 / 共 12 张'), findsOneWidget);
    final time = find
        .ancestor(
          of: find.text('标注订单时间'),
          matching: find.byType(MergeSemantics),
        )
        .first;
    expect(
      tester
          .widget<HyperCheck>(
            find.descendant(of: time, matching: find.byType(HyperCheck)),
          )
          .value,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('快捷用餐证明在小屏和大字时能选择、编辑备注与打开详情入口', (tester) async {
    const variant = LedgerGoldenVariant(
      id: 'android_compact',
      size: Size(360, 800),
      brightness: Brightness.dark,
      textScale: 2,
    );
    await _pump(tester, const MealProofOrderSelectScreen(), variant);
    await tester.tap(find.text('添加备注'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '项目午餐');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('项目午餐'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 笔'), findsOneWidget);
    expect(find.text('合计 ¥154.64'), findsOneWidget);
    await expectLater(
      find.byKey(ledgerGoldenBoundaryKey),
      matchesGoldenFile('baselines/quick-orders-${variant.fileStem}.png'),
    );
    await tester.tap(find.text('无发票'));
    await tester.pumpAndSettle();
    expect(find.text('筛选外 2 笔'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -680));
    await tester.pumpAndSettle();
    expect(find.byTooltip('查看订单详情').hitTestable(), findsOneWidget);
    expect(find.text('导出用餐证明').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
