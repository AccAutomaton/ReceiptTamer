import 'dart:math';

/// Positive keys refer to existing rows. Negative keys refer to a fixed batch
/// position, never a guessed database ID.
class PairItem {
  const PairItem(
    this.key,
    this.name,
    this.cents,
    this.date, {
    this.delivery,
    this.billable,
    this.version,
  });
  final int key, cents;
  final String name;
  final DateTime date;
  final int? delivery, billable;
  final String? version;

  /// Both values describe the same deduction. Conflicting or impossible
  /// amounts cannot substantiate either a single order or a group.
  int? get basis {
    final fee = delivery, amount = billable;
    if (fee != null && (fee < 0 || fee >= cents)) return null;
    if (amount != null && (amount <= 0 || amount > cents)) return null;
    if (fee != null && amount != null && cents - fee != amount) return null;
    return amount ?? (fee == null ? null : cents - fee);
  }

  String get normalized => normalizeParty(name);
}

String normalizeParty(String value) => String.fromCharCodes(
  value.trim().runes.map((c) => c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c),
).replaceAll(RegExp(r'\s+'), ' ');

class PairHistory {
  const PairHistory(this.invoice, this.orders, {this.trusted = false});
  final PairItem invoice;
  final List<PairItem> orders;
  final bool trusted;
  String? get shop {
    final shops = orders.map((e) => e.normalized).toSet();
    return shops.length == 1 && shops.first.isNotEmpty ? shops.first : null;
  }
}

class PairChoice {
  PairChoice(
    this.orders,
    this.gap,
    this.evidence,
    this.history,
    this.typical,
    this.age,
  );
  final List<PairItem> orders;
  final int gap, history, age;
  final bool evidence, typical;
  int get rank =>
      (evidence ? 100 : 0) +
      (history > 0 ? 30 : 0) +
      (typical ? 20 : 0) +
      (gap == 0 ? 5 : 0) -
      min(age ~/ 7, 9);
}

class PairPreview {
  PairPreview(
    this.invoice,
    this.choices, {
    required bool complete,
    required this.historyConflict,
    this.hasHistoricalAlternative = false,
    this.candidateOrders = const {},
  }) : _complete = complete && !hasHistoricalAlternative;
  final PairItem invoice;
  final List<PairChoice> choices;
  final bool historyConflict, hasHistoricalAlternative;

  /// Includes matches beyond the eight combinations displayed in the UI.
  final Set<int> candidateOrders;
  bool _complete;
  bool get complete => _complete;
  bool overlap = false;
  bool get ambiguous =>
      !complete || historyConflict || overlap || choices.length != 1;
}

class Pairing {
  const Pairing({this.budget = 12000, this.maxSize = 6});
  final int budget, maxSize;

  List<PairPreview> suggest(
    List<PairItem> invoices,
    List<PairItem> orders,
    List<PairHistory> history, {
    bool complete = true,
    bool currentBatchOnly = false,
  }) {
    final results = <PairPreview>[];
    final used = <int, PairPreview>{};
    final prior = <String, Map<int, PairHistory>>{};
    for (final sample in history) {
      final seller = sample.invoice.normalized;
      if (seller.isNotEmpty) {
        (prior[seller] ??= {}).putIfAbsent(sample.invoice.key, () => sample);
      }
    }
    var exhaustive = complete;
    final limit = maxSize.clamp(0, 6);
    for (final invoice in invoices) {
      final samples =
          prior[invoice.normalized]?.values ?? const <PairHistory>[];
      final shops = <String?, List<PairHistory>>{};
      for (final sample in samples) {
        (shops[sample.shop] ??= []).add(sample);
      }
      final groups = <String, List<PairItem>>{};
      final ids = <int>{};
      for (final order in orders) {
        if (order.date.isAfter(invoice.date)) continue;
        final shop = order.normalized;
        if (!ids.add(order.key) || shop.isEmpty || order.cents <= 0) {
          exhaustive = false;
          continue;
        }
        if ((order.delivery != null || order.billable != null) &&
            order.basis == null) {
          exhaustive = false;
        }
        // An observed shop is a ranking signal. Excluding other shops here
        // could conceal a competing invoice or a second branch of the seller.
        (groups[shop] ??= []).add(order);
      }

      final options = <PairChoice>[];
      final competing = <int>{};
      final requireNewOrder = currentBatchOnly && invoice.key > 0;
      var hidden = false;
      var left = budget;
      final searches = <_ShopSearch>[];
      for (final entry in groups.entries) {
        if (entry.value.length > limit) exhaustive = false;
        searches.add(_ShopSearch(entry.value, shops[entry.key] ?? const []));
      }
      // Visit singletons before groups, so a large shop cannot consume the
      // entire budget before we examine a different shop's single orders.
      search:
      for (var size = 1; size <= limit; size++) {
        for (final search in searches) {
          if (search.rows.length < size) continue;
          final taken = <PairItem>[];
          void visit(int start, int remaining, int paid, int net, int unknown) {
            for (var i = start; i <= search.rows.length - remaining; i++) {
              if (left <= 0) {
                exhaustive = false;
                left = -1;
                return;
              }
              final order = search.rows[i];
              final basis = order.basis;
              final sum = paid + order.cents;
              final adjusted = net + (basis ?? order.cents);
              final missing = unknown + (basis == null ? 1 : 0);
              taken.add(order);
              if (remaining > 1) {
                // Never prune by gross paid amount. Already known deductions
                // may make a much larger group an exact billable match.
                visit(i + 1, remaining - 1, sum, adjusted, missing);
              } else {
                left--;
                final gap = sum - invoice.cents;
                final unexplained = adjusted - invoice.cents;
                final explicit = missing == 0 && unexplained == 0;
                final typical = search.gaps.contains((size, gap));
                final allowance = max(1000 * size, invoice.cents ~/ 4);
                if (gap >= 0 &&
                    (explicit ||
                        typical ||
                        gap <= allowance ||
                        (missing > 0 &&
                            unexplained >= 0 &&
                            unexplained <= allowance))) {
                  // Record every conflict before the UI filters and ranks
                  // options, including matches for entirely historical bills.
                  for (final candidate in taken) {
                    competing.add(candidate.key);
                  }
                  if (requireNewOrder && taken.every((o) => o.key > 0)) {
                    hidden = true;
                  } else {
                    options.add(
                      PairChoice(
                        List.unmodifiable(taken),
                        gap,
                        explicit,
                        search.count,
                        typical,
                        invoice.date.difference(order.date).inDays,
                      ),
                    );
                  }
                } else if (gap > allowance) {
                  // A heuristic fee ceiling cannot prove an alternative absent.
                  exhaustive = false;
                }
              }
              taken.removeLast();
              if (left < 0) return;
            }
          }

          visit(0, size, 0, 0, 0);
          if (left < 0) break search;
        }
      }

      options.sort((a, b) {
        final rank = b.rank.compareTo(a.rank);
        if (rank != 0) return rank;
        final byAge = a.age.compareTo(b.age);
        return byAge != 0 ? byAge : a.gap.compareTo(b.gap);
      });
      final preview = PairPreview(
        invoice,
        options.take(8).toList(),
        complete: options.length <= 8,
        historyConflict: shops.containsKey(null) || shops.length > 1,
        hasHistoricalAlternative: hidden,
        candidateOrders: Set.unmodifiable(competing),
      );
      for (final key in competing) {
        final previous = used.putIfAbsent(key, () => preview);
        if (previous != preview) {
          previous.overlap = true;
          preview.overlap = true;
        }
      }
      if (!requireNewOrder || options.isNotEmpty) {
        results.add(preview);
      }
    }
    // A competing invoice's unexplored combinations can also contain the
    // apparently unique choice of an otherwise fully searched invoice.
    if (!exhaustive) {
      for (final preview in results) {
        preview._complete = false;
      }
    }
    return results;
  }
}

class _ShopSearch {
  _ShopSearch(this.rows, List<PairHistory> history)
    : count = history.length,
      gaps = {
        for (final sample in history)
          (
            sample.orders.length,
            sample.orders.fold<int>(0, (sum, o) => sum + o.cents) -
                sample.invoice.cents,
          ),
      } {
    rows.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      return byDate == 0 ? a.key.compareTo(b.key) : byDate;
    });
  }

  final List<PairItem> rows;
  final int count;
  final Set<(int, int)> gaps;
}
