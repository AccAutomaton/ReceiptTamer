import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_calendar.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';

Future<BuildContext> _host(
  WidgetTester tester, {
  double textScale = 1,
  Size size = const Size(390, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const Scaffold(body: Text('账本')),
    ),
  );
  return tester.element(find.text('账本'));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('滚轮切换到二月时月末自动收敛到闰日', (tester) async {
    final context = await _host(tester);
    final result = showHyperDatePicker(
      context: context,
      initialDate: DateTime(2024, 1, 31),
      firstDate: DateTime(2024),
      lastDate: DateTime(2024, 3, 5),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('2024年 1月'));
    final wheels = find.byType(MiuixNumberPicker);
    expect(wheels, findsNWidgets(2));
    await tester.drag(wheels.last, const Offset(0, -56));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('确定').hitTestable());
    expect(find.textContaining('29日'), findsOneWidget);
    await _tap(tester, find.text('确定'));
    expect(await result, DateTime(2024, 2, 29));
  });

  testWidgets('受限日历不能跳转到整月无记录的月份，跨月预选有效日', (tester) async {
    final context = await _host(tester);
    final first = DateTime(2024, 1, 9);
    final last = DateTime(2024, 3, 28);
    final result = showHyperDatePicker(
      context: context,
      initialDate: first,
      firstDate: first,
      lastDate: last,
      selectableDayPredicate: {first, last}.contains,
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('2024年 1月'));
    final months = find.byType(MiuixNumberPicker).last;
    await tester.drag(months, const Offset(0, -56));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('确定').hitTestable());
    expect(months, findsOneWidget);
    await tester.drag(months, const Offset(0, -56));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('确定').hitTestable());
    expect(find.textContaining('28日 星期'), findsOneWidget);
    await _tap(tester, find.text('确定'));
    expect(await result, last);
  });

  testWidgets('窄横屏的年月滚轮可直接取消或确认，不用滚动弹窗', (tester) async {
    final context = await _host(
      tester,
      textScale: 2,
      size: const Size(480, 320),
    );
    for (final yearOnly in [false, true]) {
      final result = showHyperPeriodPicker(
        context,
        current: DateTime(2024, 8),
        first: DateTime(2022),
        last: DateTime(2024, 11),
        yearOnly: yearOnly,
      );
      await tester.pumpAndSettle();
      final wheels = find.byType(MiuixNumberPicker);
      expect(wheels, findsNWidgets(yearOnly ? 1 : 2));
      expect(find.text('确定').hitTestable(), findsOneWidget);
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(
        tester.getRect(find.text('确定')).right,
        lessThan(tester.getRect(wheels.first).left),
      );
      await tester.drag(wheels.first, const Offset(0, 52));
      await tester.pumpAndSettle();
      await tester.tap(find.text(yearOnly ? '取消' : '确定'));
      await tester.pumpAndSettle();
      final period = await result;
      if (yearOnly) {
        expect(period, isNull);
      } else {
        expect(period!.year, lessThan(2024));
        expect(period.month, 8);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('按日区间可跨月反向选择闰日，两端都包含在结果里', (tester) async {
    final context = await _host(tester);
    final result = LedgerRangePicker.dates(
      context,
      initialStartDate: DateTime(2024, 3, 5),
      initialEndDate: DateTime(2024, 3, 20),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('3'));
    await _tap(tester, find.byTooltip('上个月'));
    await _tap(tester, find.text('29'));
    await _tap(tester, find.text('确定'));
    final dates = (await result)!;
    expect(dates.startDate, DateTime(2024, 2, 29));
    expect(dates.endDate, DateTime(2024, 3, 3));
  });

  testWidgets('极矮横屏可跨六周月份选末日，旋转后仍停在当前月份', (tester) async {
    final context = await _host(
      tester,
      textScale: 2,
      size: const Size(480, 320),
    );
    final result = LedgerRangePicker.dates(
      context,
      initialStartDate: DateTime(2024, 8, 1),
      initialEndDate: DateTime(2024, 8, 8),
    );
    await tester.pumpAndSettle();
    expect(find.text('1').hitTestable(), findsOneWidget);
    expect(find.text('取消').hitTestable(), findsOneWidget);
    await _tap(tester, find.text('31'));
    await _tap(tester, find.byTooltip('下个月'));
    await _tap(tester, find.text('30'));
    expect(find.text('2024-09-30'), findsOneWidget);
    expect(find.text('确定').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(320, 560);
    await tester.pumpAndSettle();
    expect(find.text('2024年09月'), findsOneWidget);
    expect(find.text('31'), findsNothing);
    await _tap(tester, find.text('确定'));
    final dates = (await result)!;
    expect(dates.startDate, DateTime(2024, 8, 31));
    expect(dates.endDate, DateTime(2024, 9, 30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏月份选择不能确认倒序，取消不带出本次修改', (tester) async {
    final context = await _host(
      tester,
      textScale: 2,
      size: const Size(480, 320),
    );
    final answer = LedgerRangePicker.months(
      context,
      initialStartMonth: DateTime(2024),
      initialEndMonth: DateTime(2024, 2),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('12月'));
    expect(find.text('开始月份不能晚于结束月份'), findsOneWidget);
    await _tap(tester, find.text('确定'));
    expect(find.byType(LedgerRangePicker), findsOneWidget);
    await _tap(tester, find.text('取消'));
    expect(await answer, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('大字小屏可改动结束日期并只保留一天', (tester) async {
    final context = await _host(
      tester,
      textScale: 2,
      size: const Size(320, 560),
    );
    final result = LedgerRangePicker.dates(
      context,
      initialStartDate: DateTime(2020, 1, 1),
      initialEndDate: DateTime(2020, 1, 31),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('2020-01-31'));
    await _tap(tester, find.text('1'));
    await _tap(tester, find.text('确定'));
    final dates = (await result)!;
    expect(dates.startDate, DateTime(2020));
    expect(dates.endDate, DateTime(2020));
  });

  testWidgets('按月选择独立调整起止年份，拒绝倒序，按闰年最后一日结算', (tester) async {
    final context = await _host(tester);
    final result = LedgerRangePicker.months(
      context,
      initialStartMonth: DateTime(2024, 1, 15),
      initialEndMonth: DateTime(2024, 2, 29),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('3月'));
    expect(find.text('开始月份不能晚于结束月份'), findsOneWidget);
    await _tap(tester, find.text('2024年03月'));
    await _tap(tester, find.byTooltip('上一年'));
    await _tap(tester, find.text('12月'));
    await _tap(tester, find.text('确定'));
    final range = (await result)!;
    expect(range.startDate, DateTime(2023, 12));
    expect(range.endDate, DateTime(2024, 2, 29));
  });

  testWidgets('手动日期不会将越界日溢出到下个月，支持紧凑输入', (tester) async {
    final context = await _host(
      tester,
      textScale: 2,
      size: const Size(320, 568),
    );
    final result = showHyperDatePicker(
      context: context,
      initialDate: DateTime(2024, 2, 15),
      firstDate: DateTime(2024),
      lastDate: DateTime(2024, 3, 1),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('手动输入日期'));
    await tester.enterText(find.byType(MiuixTextField), '2024-02-30');
    await _tap(tester, find.text('确定'));
    expect(find.text('请填写有效日期'), findsOneWidget);
    await tester.enterText(find.byType(MiuixTextField), '2024-03-02');
    await _tap(tester, find.text('确定'));
    expect(find.textContaining('可选范围'), findsOneWidget);
    await tester.enterText(find.byType(MiuixTextField), '20240229');
    await _tap(tester, find.text('确定'));
    expect(await result, DateTime(2024, 2, 29));
  });

  testWidgets('单日选中后取消不改变原记录，支持助手的完整年份范围', (tester) async {
    final context = await _host(tester);
    final result = showHyperDatePicker(
      context: context,
      initialDate: DateTime(2024, 2, 15),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('29'));
    expect(find.textContaining('29日'), findsOneWidget);
    await _tap(tester, find.text('取消'));
    expect(await result, isNull);
  });
}
