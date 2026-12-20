import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/services/invoice_page_plan.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/screens/export/invoice_page_dialog.dart';

void main() {
  const invoice = Invoice(
    id: 5,
    imagePath: 'multi.pdf',
    sellerName: '云帆餐饮管理有限公司滨江产业园店',
    invoiceNumber: '26301234567890123456',
    totalAmount: 12.80,
  );
  const other = Invoice(id: 6, imagePath: 'other.pdf', totalAmount: 22.30);
  const sources = [(invoice: invoice, pages: 3)];

  test('页数按原件确认，重试不继承其他文件或变化后的页数', () {
    const single = InvoicePagePlan.single();
    expect(single.pagesToRender(other, 1), 1);
    expect(
      () => single.pagesToRender(invoice, 3),
      throwsA(isA<LedgerChanged>()),
    );
    for (final mode in InvoicePageMode.values) {
      final plan = InvoicePagePlan.selected(sources, mode);
      expect(
        plan.pagesToRender(invoice, 3),
        mode == InvoicePageMode.first ? 1 : 3,
      );
      expect(plan.pagesToRender(other, 1), 1);
      for (final actual in [1, 2, 4]) {
        expect(
          () => plan.pagesToRender(invoice, actual),
          throwsA(isA<LedgerChanged>()),
        );
      }
      expect(() => plan.pagesToRender(other, 3), throwsA(isA<LedgerChanged>()));
      expect(() => plan.pagesToRender(other, 0), throwsFormatException);
    }
  });

  testWidgets('多页发票横竖屏可核对原件、取消或选定本次导出页数', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 648);
    addTearDown(tester.view.reset);
    final choices = <InvoicePageMode?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.85)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => HyperAction(
              onPressed: () async {
                choices.add(
                  await showDialog<InvoicePageMode>(
                    context: context,
                    builder: (_) => const InvoicePageDialog(
                      sources: [...sources, (invoice: other, pages: 2)],
                    ),
                  ),
                );
              },
              child: const Text('选择页面'),
            ),
          ),
        ),
      ),
    );

    for (final label in ['取消', '导出全部页面', '每张仅导出首页']) {
      await tester.tap(find.text('选择页面'));
      await tester.pumpAndSettle();
      expect(find.text(invoice.invoiceNumber), findsOneWidget);
      expect(find.text('3 页'), findsOneWidget);
      expect(find.text('2 页'), findsOneWidget);
      tester.view.physicalSize = label == '导出全部页面'
          ? const Size(320, 648)
          : const Size(480, 320);
      await tester.pumpAndSettle();
      if (tester.view.physicalSize.width > 400) {
        for (final action in ['导出全部页面', '每张仅导出首页', '取消']) {
          expect(find.text(action).hitTestable(), findsOneWidget);
        }
      }
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(choices, [null, InvoicePageMode.all, InvoicePageMode.first]);
  });
}
