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
  int? get basis => billable ?? (delivery == null ? null : cents - delivery!);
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
    required this.complete,
    required this.historyConflict,
  });
  final PairItem invoice;
  final List<PairChoice> choices;
  final bool complete, historyConflict;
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
  }) {
    final results = <PairPreview>[];
    final used = <int, PairPreview>{};
    for (final invoice in invoices) {
      final seen = <int>{};
      final samples = history
          .where(
            (h) =>
                invoice.normalized.isNotEmpty &&
                h.invoice.normalized == invoice.normalized &&
                seen.add(h.invoice.key),
          )
          .toList();
      final shops = samples.map((s) => s.shop).toSet();
      final groups = <String, List<PairItem>>{};
      var exhaustive = complete;
      for (final order in orders) {
        if (order.normalized.isEmpty ||
            order.cents <= 0 ||
            order.date.isAfter(invoice.date)) {
          continue;
        }
        if (shops.whereType<String>().isNotEmpty &&
            !shops.contains(order.normalized) &&
            order.normalized != invoice.normalized) {
          continue;
        }
        (groups[order.normalized] ??= []).add(order);
      }
      final options = <PairChoice>[];
      int left = budget;
      for (final entry in groups.entries) {
        final rows = entry.value
          ..sort((a, b) {
            final byDate = b.date.compareTo(a.date);
            return byDate == 0 ? a.key.compareTo(b.key) : byDate;
          });
        final prior = samples.where((h) => h.shop == entry.key).toList();
        final taken = <PairItem>[];
        void search(int start, int sum) {
          for (var i = start; i < rows.length; i++) {
            if (--left < 0) {
              exhaustive = false;
              return;
            }
            final order = rows[i];
            final total = sum + order.cents;
            final gap = total - invoice.cents;
            taken.add(order);
            final explicit =
                taken.every((o) => o.basis != null && o.basis! > 0) &&
                taken.fold<int>(0, (s, o) => s + o.basis!) == invoice.cents;
            final typical = prior.any(
              (h) =>
                  h.orders.length == taken.length &&
                  h.orders.fold<int>(0, (s, o) => s + o.cents) -
                          h.invoice.cents ==
                      gap,
            );
            // Unknown fees can justify a preview only. Do not infer a fee from
            // the gap, or discard an exact single when a batch is plausible.
            final allowance = max(1000 * taken.length, invoice.cents ~/ 4);
            if (gap >= 0 && (gap <= allowance || explicit || typical)) {
              options.add(
                PairChoice(
                  List.unmodifiable(taken),
                  gap,
                  explicit,
                  prior.length,
                  typical,
                  invoice.date.difference(order.date).inDays,
                ),
              );
            }
            if (i + 1 < rows.length &&
                total <
                    invoice.cents + max(maxSize * 1000, invoice.cents ~/ 4)) {
              if (taken.length < maxSize) {
                search(i + 1, total);
              } else if (total < invoice.cents) {
                exhaustive = false;
              }
            }
            taken.removeLast();
          }
        }

        search(0, 0);
        if (left < 0) break;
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
        complete: exhaustive && options.length <= 8,
        historyConflict: shops.contains(null) || shops.length > 1,
      );
      for (final option in options) {
        for (final row in option.orders) {
          final previous = used.putIfAbsent(row.key, () => preview);
          if (previous != preview) {
            previous.overlap = true;
            preview.overlap = true;
          }
        }
      }
      results.add(preview);
    }
    return results;
  }
}
