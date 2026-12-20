import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/pair_selection.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/screens/assistant/pair_review_card.dart';

void main() {
  final day = DateTime(2026, 12, 15);
  final invoice = PairItem(7, '测试食堂餐饮公司', 3970, day);
  final rows = [
    PairItem(2, '食堂', 2240, day, billable: 2090, delivery: 150),
    PairItem(1, '食堂', 2030, day, billable: 1880, delivery: 150),
  ];
  final exact = PairChoice(rows, 300, true, 3, true, 0);
  final alternative = PairChoice(
    [PairItem(8, '另一家店', 4200, day)],
    230,
    false,
    0,
    false,
    0,
  );
  final preview = PairPreview(
    invoice,
    [exact, alternative],
    complete: true,
    historyConflict: false,
  );

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    bool small = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: small ? AppTheme.darkTheme : AppTheme.lightTheme,
        builder: (context, route) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(small ? 2 : 1)),
          child: route!,
        ),
        home: Scaffold(
          body: SizedBox(
            width: small ? 286 : 410,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('切换组合后收起时显示已选，未知差额不归因为配送费', (tester) async {
    final selection = PairSelection();
    await show(
      tester,
      StatefulBuilder(
        builder: (context, setState) => PairReviewCard(
          preview: preview,
          selection: selection,
          onToggle: (choice) =>
              setState(() => selection.toggle(invoice, choice, [])),
        ),
      ),
    );
    expect(find.textContaining('可开票额 ¥39.70'), findsOneWidget);
    expect(find.textContaining('配送费 ¥3.00'), findsOneWidget);
    expect(find.textContaining('另一家店'), findsNothing);
    await tester.tap(find.text('查看全部 2 个组合'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('另一家店'));
    await tester.tap(find.textContaining('另一家店'));
    await tester.pumpAndSettle();
    expect(selection.selected[7], same(alternative));
    expect(find.text('实付 ¥42.00'), findsOneWidget);
    expect(find.text('差额原因待核实'), findsOneWidget);
    expect(find.textContaining('配送费'), findsNothing);
    await tester.tap(find.byType(HyperCheck));
    await tester.pumpAndSettle();
    expect(selection.selected, isEmpty);
  });

  testWidgets('跨票锁定指出占用来源，整组可开票金额不符精确到分', (tester) async {
    final selection = PairSelection()..selected[-3] = exact;
    final other = PairPreview(
      PairItem(9, invoice.name, 3972, day),
      [PairChoice(rows, 298, false, 0, false, 0)],
      complete: false,
      historyConflict: true,
    )..overlap = true;
    await show(
      tester,
      PairReviewCard(
        preview: other,
        selection: selection,
        onToggle: (_) => fail('不能抢占'),
      ),
      small: true,
    );
    expect(find.text('可开票额低于票面 ¥0.02'), findsOneWidget);
    expect(find.text('订单已用于附件 3'), findsOneWidget);
    expect(find.byType(HyperCheck), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('只读预览保留候选明细，主卡和展开层都不能勾选', (tester) async {
    await show(
      tester,
      PairReviewCard(
        preview: preview,
        selection: PairSelection(),
        onToggle: null,
      ),
    );
    expect(find.byType(HyperCheck), findsNothing);
    await tester.tap(find.text('查看全部 2 个组合'));
    await tester.pumpAndSettle();
    expect(find.textContaining('另一家店'), findsOneWidget);
    expect(find.byType(HyperCheck), findsNothing);
  });

  testWidgets('确认单按本次写入汇总，区分既有票、新票与未写入草稿', (tester) async {
    final draft = IntakeDraft(
      isInvoice: true,
      path: 'bill.pdf',
      hash: 'source',
      date: day,
      amountCents: 3971,
      checked: true,
    );
    final plan = JournalPlan(
      snapshot: const LedgerSnapshot('book', 1),
      branch: 'a',
      turn: 1,
      drafts: [draft, draft.copyWith(checked: false)],
      selected: {7: exact},
      preselected: {7},
    );
    await show(
      tester,
      PairSaveSummary(plan: plan, previews: [preview]),
      small: true,
    );
    expect(
      PairSaveCounts(plan).message,
      '已保存 1 张发票。已关联 2 笔订单。1 张新发票待关联。另有 1 份留在待办。',
    );
    expect(find.text('新增发票 1 张 · 票面 ¥39.71'), findsOneWidget);
    expect(find.text('发票 #7'), findsOneWidget);
    expect(find.text('店铺授权预选'), findsOneWidget);
    expect(find.text('建立 2 条关联'), findsOneWidget);
    expect(find.text('1 张新发票保留待关联'), findsOneWidget);
    expect(find.text('另有 1 份保留在草稿中'), findsOneWidget);
    expect(find.byType(HyperCheck), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
