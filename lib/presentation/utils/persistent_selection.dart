/// Keeps selected records available while the visible list is replaced by a
/// search or filter result.
class PersistentSelection<T> {
  PersistentSelection(this._idOf);

  final int? Function(T item) _idOf;
  final Map<int, T> _itemsById = <int, T>{};

  Set<int> get ids => Set<int>.unmodifiable(_itemsById.keys);
  List<MapEntry<int, T>> get entries => List.unmodifiable(_itemsById.entries);
  int get length => _itemsById.length;
  bool get isEmpty => _itemsById.isEmpty;
  bool get isNotEmpty => _itemsById.isNotEmpty;

  bool containsId(int? id) => id != null && _itemsById.containsKey(id);

  void toggle(T item) {
    final id = _idOf(item);
    if (id == null) return;
    if (_itemsById.containsKey(id)) {
      _itemsById.remove(id);
    } else {
      _itemsById[id] = item;
    }
  }

  /// Add every visible item without discarding selections hidden by filters.
  void selectVisible(Iterable<T> items) {
    for (final item in items) {
      final id = _idOf(item);
      if (id != null) _itemsById[id] = item;
    }
  }

  /// Toggle every visible item without changing hidden selections.
  void invertVisible(Iterable<T> items) {
    for (final item in items) {
      final id = _idOf(item);
      if (id == null) continue;
      if (_itemsById.containsKey(id)) {
        _itemsById.remove(id);
      } else {
        _itemsById[id] = item;
      }
    }
  }

  /// Refresh cached copies for selected records that are visible again.
  /// Keep other selections when an edited record moves out of the active filter.
  void refreshRecord(int id, T? record) {
    if (!_itemsById.containsKey(id)) return;
    if (record == null) {
      _itemsById.remove(id);
    } else if (_idOf(record) == id) {
      _itemsById[id] = record;
    }
  }

  /// 从完整查询结果核对全部勾选，保留原勾选顺序，包括当前筛选外的单据。
  void refreshSnapshot(Iterable<T> items) {
    final byId = {for (final item in items) _idOf(item): item};
    for (final id in ids) {
      refreshRecord(id, byId[id]);
    }
  }

  /// 仓库批量查询不保证顺序。按请求顺序返回仍存在的单据。
  Future<List<T>> resolve(Future<List<T>> Function(List<int>) fetch) async {
    final requested = _itemsById.keys.toList(growable: false);
    if (requested.isEmpty) return [];
    final records = await fetch(requested);
    final byId = {for (final item in records) _idOf(item): item};
    return [for (final id in requested) ?byId[id]];
  }

  void refreshVisible(Iterable<T> items) {
    for (final item in items) {
      final id = _idOf(item);
      if (id != null && _itemsById.containsKey(id)) {
        _itemsById[id] = item;
      }
    }
  }

  double sum(double Function(T item) valueOf) =>
      _itemsById.values.fold<double>(0, (total, item) => total + valueOf(item));

  void clear() => _itemsById.clear();
}
