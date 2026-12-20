import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/presentation/utils/persistent_selection.dart';

void main() {
  test('filter changes preserve hidden selections and their totals', () {
    final selection = PersistentSelection<_Record>((record) => record.id);
    const firstPage = [_Record(1, 10), _Record(2, 20)];
    const filteredPage = [_Record(3, 30)];

    selection.selectVisible(firstPage);
    selection.selectVisible(filteredPage);

    expect(selection.ids, {1, 2, 3});
    expect(selection.sum((record) => record.amount), 60);

    selection.invertVisible(filteredPage);

    expect(selection.ids, {1, 2});
    expect(selection.sum((record) => record.amount), 30);
  });

  test('编辑后重算筛选外金额，删除只移除这一项，不回填已取消的选择', () {
    final selection = PersistentSelection<_Record>((record) => record.id);
    selection.selectVisible(const [_Record(1, 10), _Record(2, 20)]);
    selection.refreshRecord(1, const _Record(1, 30));
    expect(selection.sum((record) => record.amount), 50);
    selection.refreshRecord(1, null);
    selection.refreshRecord(1, const _Record(1, 40));
    expect(selection.ids, {2});
    expect(selection.sum((record) => record.amount), 20);
  });

  test('批量回读尊重勾选顺序，不恢复刷新期间主动取消的项', () async {
    final selection = PersistentSelection<_Record>((record) => record.id);
    selection.selectVisible(const [
      _Record(3, 30),
      _Record(1, 10),
      _Record(2, 20),
    ]);
    final fresh = await selection.resolve((ids) async {
      expect(ids, [3, 1, 2]);
      return const [_Record(2, 29), _Record(3, 35), _Record(4, 100)];
    });
    expect(fresh.map((row) => row.id), [3, 2]);
    selection.toggle(const _Record(3, 30));
    selection.refreshSnapshot(fresh);
    expect(selection.ids, {2});
    expect(selection.sum((row) => row.amount), 29);
  });

  test('visible refresh updates cached selected record values', () {
    final selection = PersistentSelection<_Record>((record) => record.id);
    selection.toggle(const _Record(1, 10));

    selection.refreshVisible(const [_Record(1, 42), _Record(2, 99)]);

    expect(selection.ids, {1});
    expect(selection.sum((record) => record.amount), 42);
  });
}

class _Record {
  const _Record(this.id, this.amount);

  final int id;
  final double amount;
}
