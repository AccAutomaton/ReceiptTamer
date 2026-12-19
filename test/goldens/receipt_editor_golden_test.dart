import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_edit_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_edit_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_editor.dart';

import 'harness/ledger_golden_harness.dart';

void main() {
  setUpAll(loadLedgerGoldenFonts);
  for (final variant in LedgerGoldenVariants.representative) {
    for (final invoice in [true, false]) {
      final name = invoice ? 'invoice-editor' : 'order-editor';
      testWidgets('手动录入保留识别、历史名称、保存与未提交的金额 $name ${variant.fileStem}', (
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
                    ? const InvoiceEditScreen(initialOrderIds: [7, 8])
                    : const OrderEditScreen(),
              ),
            ),
          ),
        );
        await tester.settleLedgerGolden();
        expect(tester.takeException(), isNull);
        expect(find.text(invoice ? '选择文件' : '选择图片'), findsOneWidget);
        expect(find.text('OCR 识别'), findsOneWidget);
        expect(find.text('保存').hitTestable(), findsOneWidget);
        await expectLater(
          find.byKey(ledgerGoldenBoundaryKey),
          matchesGoldenFile('baselines/$name-${variant.fileStem}.png'),
        );
        // 提交一次即可定位全部缺项，校验结果不得覆盖工具栏。
        await tester.tap(find.text('OCR 识别'));
        await tester.pumpAndSettle();
        expect(find.text('拍照').hitTestable(), findsOneWidget);
        expect(find.text('从相册选择').hitTestable(), findsOneWidget);
        expect(find.text('选择 PDF'), invoice ? findsOneWidget : findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('OCR 识别').hitTestable(), findsOneWidget);
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(
          find.text(invoice ? '请选择发票图片或 PDF' : '请选择订单图片').hitTestable(),
          findsOneWidget,
        );
        expect(find.text('请输入金额'), findsOneWidget);
        expect(find.text(invoice ? '请选择开票日期' : '请选择日期'), findsOneWidget);
        expect(find.text('请选择用餐时段'), invoice ? findsNothing : findsOneWidget);
        if (!invoice) {
          await tester.ensureVisible(find.text('午餐'));
          await tester.tap(find.text('午餐'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<MealTimeField>(find.byType(MealTimeField)).value,
            MealTime.lunch,
          );
        }
        final amount = find.byType(AppAmountField);
        await tester.ensureVisible(amount);
        await tester.enterText(amount, '35.80');
        await tester.pumpAndSettle();
        expect(find.text('请输入金额'), findsNothing);
        expect(find.text('请选择用餐时段'), findsNothing);
        final history = find.byTooltip('从历史记录选择');
        await tester.ensureVisible(history);
        await tester.pumpAndSettle();
        await tester.tap(history);
        await tester.pumpAndSettle();
        final search = find.byWidgetPredicate(
          (w) =>
              w is AppTextField && w.textInputAction == TextInputAction.search,
        );
        await tester.enterText(search, '江');
        await tester.pumpAndSettle();
        expect(find.text('旧街'), findsNothing);
        expect(find.text(invoice ? '4 张发票' : '4 笔订单'), findsOneWidget);
        await tester.tap(find.text('滨江'));
        await tester.pumpAndSettle();
        expect(tester.widget<AppAmountField>(amount).controller!.text, '35.80');
        expect(find.text('滨江'), findsOneWidget);
        if (invoice) expect(find.text('已选 2 笔'), findsOneWidget);
        await tester.tap(history);
        await tester.pumpAndSettle();
        expect(find.text('旧街'), findsOneWidget);
        await tester.enterText(search, '  aB 店  ');
        await tester.pumpAndSettle();
        await tester.tap(find.text('使用“aB 店”'));
        await tester.pumpAndSettle();
        expect(find.text('aB 店'), findsOneWidget);
        await tester.tap(history);
        await tester.pumpAndSettle();
        expect(tester.widget<AppTextField>(search).controller!.text, 'aB 店');
        await tester.tap(find.byTooltip('清空搜索'));
        await tester.pumpAndSettle();
        expect(find.text('旧街'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('aB 店'), findsOneWidget);
        final idField = find.byType(ReceiptTextField).last;
        await tester.ensureVisible(idField);
        const id = 'QA-2026121900000000000000000000000000000';
        await tester.enterText(idField, 'QA-\n${id.substring(3)}');
        await tester.pumpAndSettle();
        expect(tester.widget<ReceiptTextField>(idField).controller.text, id);
        expect(
          tester.getSize(idField).height,
          greaterThan(
            tester.getSize(find.byType(ReceiptTextField).first).height,
          ),
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 310);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(find.byTooltip('保存').hitTestable(), findsOneWidget);
        expect(tester.widget<AppAmountField>(amount).controller!.text, '35.80');
        expect(tester.takeException(), isNull);
      });
    }
  }
}

class _Orders extends OrderRepository {
  @override
  Future<List<Map<String, dynamic>>> getShopNamesWithCount() async => const [
    {'shop_name': '旧街', 'count': 8},
    {'shop_name': '滨江', 'count': 4},
  ];
}

class _Invoices extends InvoiceRepository {
  @override
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() async => const [
    {'seller_name': '旧街', 'count': 8},
    {'seller_name': '滨江', 'count': 4},
  ];
}
