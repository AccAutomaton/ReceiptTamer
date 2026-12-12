import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;

/// Serialize access to the live ledger and its files in the owning isolate.
/// Other isolates may process snapshots, never a live database handle.
abstract final class LedgerCoordinator {
  static final _root = _Queue();
  static final _scope = Object();

  // These counters invalidate in-flight UI work. Persistent plans and undo
  // must still check the database identity and row versions in a transaction.
  static int _generation = 0;
  static int _revision = 0;
  static final restored = ValueNotifier<int>(0);
  static final changed = ValueNotifier<int>(0);

  static int get generation => _generation;
  static int get revision => _revision;

  static void didChange() {
    _revision++;
    runZoned(() => changed.value = _revision, zoneValues: {_scope: null});
  }

  static void didRestore() {
    _generation++;
    didChange();
    // Invalidate listeners immediately, but keep any refresh they start behind
    // the owner until the replacement database has been reopened and checked.
    runZoned(() => restored.value = _generation, zoneValues: {_scope: null});
  }

  /// Manual insert IDs and affected row counts signal successful commits.
  static Future<int> write(Future<int> Function() operation) => run(() async {
    final count = await operation();
    if (count > 0) didChange();
    return count;
  }, generation: generation);

  /// Nested operations queue under their caller instead of waiting on it.
  /// A callback that outlives its scope has no right to bypass the root queue.
  /// Check any captured UI versions *after* acquiring the slot.
  static Future<T> run<T>(
    Future<T> Function() operation, {
    int? generation,
    int? revision,
  }) {
    final scope = Zone.current[_scope] as _Queue?;
    final queue = scope != null && scope.open ? scope : _root;
    return queue.enqueue(() {
      if ((generation != null && generation != _generation) ||
          (revision != null && revision != _revision)) {
        throw const LedgerChanged();
      }
      return operation();
    });
  }
}

class LedgerChanged implements Exception {
  const LedgerChanged();

  @override
  String toString() => '账本已变化，请刷新后重新确认';
}

class _Queue {
  bool open = true;
  Future<void>? _tail;

  Future<T> enqueue<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    if (previous != null) await previous;
    final children = _Queue();
    try {
      return await runZoned(
        operation,
        zoneValues: {LedgerCoordinator._scope: children},
      );
    } finally {
      // Drain even an unawaited nested call before allowing the next owner
      // to replace or close the database. Never retain a completed Zone.
      children.open = false;
      final pending = children._tail;
      if (pending != null) await pending;
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }
}
