import 'package:flutter/foundation.dart' show setEquals;

import 'intake.dart';
import 'pairing.dart';

/// One review page. Only preserve explicit decisions about the same records.
/// Automatic choices always have to be granted again by the current preview.
class PairSelection {
  final selected = <int, PairChoice>{};
  final preselected = <int>{};
  final _decisions = <int, Set<Record>?>{};

  int? owner(int bill, PairChoice choice) {
    for (final entry in selected.entries) {
      if (entry.key == bill) continue;
      if (entry.value.orders.any(
        (o) => choice.orders.any((c) => o.key == c.key),
      )) {
        return entry.key;
      }
    }
    return null;
  }

  void toggle(PairItem bill, PairChoice choice, List<IntakeDraft> drafts) {
    final key = bill.key;
    if (owner(key, choice) != null) return;
    preselected.remove(key);
    if (selected[key] == choice) {
      selected.remove(key);
      _decisions[key] = null;
    } else {
      selected[key] = choice;
      _decisions[key] = _identity(bill, choice, drafts);
    }
  }

  void clearVisible() {
    selected.clear();
    preselected.clear();
  }

  void refresh(
    List<PairPreview> previews,
    Map<int, PairChoice> automatic,
    List<IntakeDraft> drafts,
  ) {
    clearVisible();
    for (final entry in _decisions.entries.toList()) {
      final decision = entry.value;
      if (decision == null) continue;
      final preview = previews
          .where((p) => p.invoice.key == entry.key)
          .firstOrNull;
      final match = preview?.choices
          .where(
            (candidate) => setEquals(
              decision,
              _identity(preview.invoice, candidate, drafts),
            ),
          )
          .firstOrNull;
      if (match == null || owner(entry.key, match) != null) {
        // Do not resurrect a choice if a later edit happens to restore old values.
        _decisions[entry.key] = null;
      } else {
        selected[entry.key] = match;
      }
    }
    for (final entry in automatic.entries) {
      if (_decisions.containsKey(entry.key) ||
          owner(entry.key, entry.value) != null) {
        continue;
      }
      selected[entry.key] = entry.value;
      preselected.add(entry.key);
    }
  }

  Set<Record> _identity(
    PairItem bill,
    PairChoice choice,
    List<IntakeDraft> drafts,
  ) {
    Record item(PairItem row, bool invoice) {
      final draft = row.key < 0 ? drafts[-row.key - 1] : null;
      return (
        invoice,
        row.key,
        row.version,
        row.name,
        row.date,
        row.cents,
        row.delivery,
        row.billable,
        draft?.hash,
        draft?.number,
        draft?.mealType,
        draft?.date,
      );
    }

    return {
      item(bill, true),
      for (final order in choice.orders) item(order, false),
    };
  }
}
