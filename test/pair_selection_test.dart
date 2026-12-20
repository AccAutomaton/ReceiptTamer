import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/pair_selection.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';

void main() {
  final day = DateTime(2026, 12, 18);
  final invoice = PairItem(-1, '销售方', 3970, day);
  final first = PairItem(-2, '食堂', 2240, day, delivery: 150);
  final second = PairItem(8, '食堂', 2030, day, delivery: 150, version: 'v1');
  final drafts = [
    const IntakeDraft(
      path: 'one.pdf',
      isInvoice: true,
      hash: '1',
      number: '3007',
    ),
    const IntakeDraft(
      path: 'one.png',
      isInvoice: false,
      hash: '2',
      number: '1008',
    ),
  ];
  PairChoice group([PairItem? other]) =>
      PairChoice([first, other ?? second], 300, true, 0, false, 0);
  PairPreview preview(PairChoice choice) =>
      PairPreview(invoice, [choice], complete: true, historyConflict: false);

  test('重新检查后仅保留相同票、同一组订单的主动选择，禁止其他发票抢占', () {
    final selection = PairSelection();
    final choice = group();
    selection.toggle(invoice, choice, drafts);
    selection.clearVisible();
    final latest = group();
    selection.refresh([preview(latest)], {9: latest}, drafts);
    expect(selection.selected, {-1: latest});
    expect(selection.preselected, isEmpty);
    expect(selection.owner(9, latest), -1);
    selection.toggle(PairItem(9, '另一张票', 3970, day), latest, drafts);
    expect(selection.selected, {-1: latest});
    final revised = group(
      PairItem(8, '食堂', 2030, day, delivery: 150, version: 'v2'),
    );
    selection.refresh([preview(revised)], {}, drafts);
    expect(selection.selected, isEmpty);
    selection.refresh([preview(latest)], {-1: latest}, drafts);
    expect(selection.selected, isEmpty);
  });

  test('同一张图片改了单号或辅助金额后需重新确认', () {
    for (final change in [false, true]) {
      final selection = PairSelection();
      selection.toggle(invoice, group(), drafts);
      final changed = change
          ? group()
          : group(PairItem(8, '食堂', 2030, day, delivery: 100, version: 'v1'));
      selection.refresh(
        [preview(changed)],
        {},
        [
          drafts.first,
          change ? drafts.last.copyWith(number: '2008') : drafts.last,
        ],
      );
      expect(selection.selected, isEmpty);
    }
  });

  test('手动取消的组合不会被再次预选，未操作的预选按最新授权同步', () {
    final selection = PairSelection();
    final choice = group();
    final current = preview(choice);
    selection.refresh([current], {-1: choice}, drafts);
    expect(selection.preselected, {-1});
    selection.refresh([current], {}, drafts);
    expect(selection.selected, isEmpty);
    selection.refresh([current], {-1: choice}, drafts);
    selection.toggle(invoice, choice, drafts);
    selection.refresh([current], {-1: choice}, drafts);
    expect(selection.selected, isEmpty);
    expect(selection.preselected, isEmpty);
  });
}
