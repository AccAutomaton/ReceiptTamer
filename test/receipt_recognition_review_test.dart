import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_recognition_review.dart';

Future<BuildContext> _host(WidgetTester tester) async {
  late BuildContext host;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          host = context;
          return const Scaffold();
        },
      ),
    ),
  );
  return host;
}

void main() {
  test('无效日期、溢出时间和缺失时间不会产生错误餐次', () {
    for (final text in [
      '2026-02-29 08:15',
      '2026/04/31',
      '2026年1月2日 24:00',
      '2026-01-01 10:88',
    ]) {
      expect(DateFormatter.parseDateTimeToOrderDateAndMealTime(text), (
        null,
        null,
      ));
    }
    expect(DateFormatter.parseDateTimeToOrderDateAndMealTime('2024年2月29日'), (
      '2024-02-29',
      null,
    ));
    expect(
      DateFormatter.parseDateTimeToOrderDateAndMealTime('2024-02-29T00:00:00'),
      ('2024-02-29', MealTime.breakfast),
    );
    expect(
      DateFormatter.parseDateTimeToOrderDateAndMealTime('2024/2/29 10：01'),
      ('2024-02-29', MealTime.lunch),
    );
  });

  testWidgets('相同金额无需确认，自动补空项，单号保留前导零，日期不隐含早餐', (tester) async {
    final host = await _host(tester);
    final result = await reviewRecognition(
      host,
      OcrResult.orderSuccess(
        shopName: ' 北岸 ',
        amount: 19.7,
        orderTime: '2026年12月19日',
        orderNumber: '000123',
      ),
      amount: '19.70',
      date: null,
      name: '',
      number: '',
    );
    expect(result, (
      amount: null,
      date: DateTime(2026, 12, 19),
      meal: null,
      name: '北岸',
      number: '000123',
    ));
    expect(find.byType(HyperCheck), findsNothing);
  });

  testWidgets('单独选择冲突字段并取消一个空项，只写回选择的项', (tester) async {
    final host = await _host(tester);
    final pending = reviewRecognition(
      host,
      OcrResult.orderSuccess(
        shopName: '北岸',
        amount: 29.85,
        orderTime: '2026-12-19 18:15:00',
        orderNumber: '005',
      ),
      amount: '19.70',
      date: DateTime(2026, 12, 19),
      meal: MealTime.breakfast,
      name: '',
      number: '',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<HyperCheck>(find.byType(HyperCheck))
          .map((w) => w.value),
      [false, false, true, true],
    );
    expect(find.text('日期'), findsNothing);
    expect(find.text('早餐'), findsOneWidget);
    await tester.tap(find.text('晚餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(HyperCheck).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入 2 项'));
    await tester.pumpAndSettle();
    expect(await pending, (
      amount: null,
      date: null,
      meal: MealTime.dinner,
      name: '北岸',
      number: null,
    ));
  });

  testWidgets('发票冲突默认不覆盖，取消不应用任何结果', (tester) async {
    final host = await _host(tester);
    final pending = reviewRecognition(
      host,
      OcrResult.invoiceSuccess(
        invoiceNumber: '00123',
        invoiceDate: '2026-02-30',
        totalAmount: 0,
        sellerName: '测试商家',
      ),
      amount: '12',
      date: null,
      name: '原销售方',
      number: '0123',
    );
    await tester.pumpAndSettle();
    expect(find.text('开票日期'), findsNothing);
    expect(find.text('价税合计'), findsNothing);
    expect(find.text('00123'), findsOneWidget);
    expect(
      tester
          .widgetList<HyperCheck>(find.byType(HyperCheck))
          .map((w) => w.value),
      [false, false],
    );
    await tester.tap(find.text('填入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await pending, isNull);
  });
}
