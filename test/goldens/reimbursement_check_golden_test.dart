import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/providers/export_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/reimbursement_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/main_shell.dart';
import 'package:receipt_tamer/presentation/providers/reimbursement_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/reimbursement_check_screen.dart';

import 'harness/ledger_golden_harness.dart';

void main() {
  setUpAll(loadLedgerGoldenFonts);

  for (final variant in LedgerGoldenVariants.representative) {
    testWidgets('报销选择、同票联动与底部合计 ${variant.fileStem}', (tester) async {
      addTearDown(tester.resetLedgerGoldenView);
      await tester.pumpLedgerGolden(
        variant: variant,
        child: ProviderScope(
          overrides: [exportProvider.overrideWith(_SelectedOrders.new)],
          child: Builder(
            builder: (context) => AppTypography.applyUiTextSize(
              context: context,
              child: MainShellLayout(
                selectedIndex: MainDestination.export.index,
                onDestinationSelected: (_) {},
                child: const ReimbursementScreen(),
              ),
            ),
          ),
        ),
      );
      await tester.settleLedgerGolden();
      final next = find.byKey(const ValueKey('reimbursement-export-next'));
      final nav = find.byType(GlassNavigationBar);
      expect(
        tester.getBottomLeft(next).dy,
        lessThan(tester.getTopLeft(nav).dy),
      );
      expect(find.text('按订单导出'), findsOneWidget);
      expect(find.text('按发票导出'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile('baselines/reimbursement-${variant.fileStem}.png'),
      );
    });
    testWidgets('reimbursement check ${variant.fileStem}', (tester) async {
      addTearDown(tester.resetLedgerGoldenView);
      await tester.pumpLedgerGolden(
        variant: variant,
        child: ProviderScope(
          overrides: [
            reimbursementProvider.overrideWith(
              () => _GoldenReimbursementNotifier(_state),
            ),
          ],
          child: const ReimbursementCheckScreen(),
        ),
      );
      await tester.settleLedgerGolden();

      expect(tester.takeException(), isNull);
      expect(find.text('检查关联'), findsOneWidget);
      expect(find.text('包含范围外关联订单'), findsOneWidget);

      await expectLater(
        find.byKey(ledgerGoldenBoundaryKey),
        matchesGoldenFile(
          'baselines/reimbursement-check-${variant.fileStem}.png',
        ),
      );
    });
  }
}

final _rangeOrders = <Order>[
  const Order(
    id: 101,
    shopName: '南风小馆',
    amount: 36,
    orderDate: '2026-07-10',
    mealTime: 'lunch',
    createdAt: '2026-07-10T12:30:00+08:00',
  ),
  const Order(
    id: 102,
    shopName: '青禾餐厅',
    amount: 28.5,
    orderDate: '2026-07-08',
    mealTime: 'dinner',
    createdAt: '2026-07-08T19:00:00+08:00',
  ),
  const Order(
    id: 103,
    shopName: '云栖食堂',
    amount: 42,
    orderDate: '2026-07-07',
    mealTime: 'lunch',
    createdAt: '2026-07-07T13:00:00+08:00',
  ),
];

const _outsideOrder = Order(
  id: 104,
  shopName: '南风小馆',
  amount: 22,
  orderDate: '2026-07-06',
  mealTime: 'dinner',
  createdAt: '2026-07-06T19:00:00+08:00',
);

final _state = ReimbursementState(
  startDate: DateTime(2026, 7, 7),
  endDate: DateTime(2026, 7, 11),
  rangeOrders: _rangeOrders,
  invoiceIds: const {201, 202},
  outOfRangeOrderIds: const {104},
  closureOrderIds: const {101, 102, 103, 104},
  closureOrders: [..._rangeOrders, _outsideOrder],
);

class _GoldenReimbursementNotifier extends ReimbursementNotifier {
  _GoldenReimbursementNotifier(this.initialState);

  final ReimbursementState initialState;

  @override
  ReimbursementState build() => initialState;
}

class _SelectedOrders extends ExportNotifier {
  @override
  ExportState build() => ExportState(
    availableOrders: [..._rangeOrders, _outsideOrder],
    knownOrdersById: {
      for (final item in [..._rangeOrders, _outsideOrder]) item.id!: item,
    },
    orderInvoiceCount: const {101: 1, 102: 1, 103: 0, 104: 1},
    orderInvoices: const {
      101: {201},
      102: {202},
      104: {201},
    },
    selectedIds: const {101},
    cascadeIds: const {104},
  );

  @override
  Future<void> loadAvailableOrders({bool clearSelection = false}) async {}
}
