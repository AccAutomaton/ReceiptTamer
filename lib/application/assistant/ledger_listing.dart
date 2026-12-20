part of 'ledger_reader.dart';

/// A display row is backed by either a checked record link or a shop query.
/// Amounts stay in cents. A name containing punctuation is never parsed as UI.
typedef LedgerLine = ({
  String name,
  String? detail,
  bool? linked,
  int cents,
  LedgerLink? link,
  LedgerStep? shop,
});

/// Only the visible rows are kept in chat. Older pages can be revisited at the
/// original date and revision without retaining an entire ledger per message.
class LedgerListing {
  LedgerListing._(Object scope, _Page page, this.title, List<LedgerLink> links)
    : cents = page.cents,
      count = page.rows.length,
      invoice = page.query.kind == _Kind.invoices,
      shopCount = page.shops.length,
      number = page.offset ~/ _Page._size + 1,
      pages =
          ((page.grouped ? page.shops.length : page.rows.length) / _Page._size)
              .ceil(),
      lines = List.unmodifiable([
        for (final (index, shop) in page.groups.indexed)
          (
            name: shop.name.isEmpty ? '未命名店铺' : shop.name,
            detail: '${shop.rows.length} 笔',
            linked: null,
            cents: shop.cents,
            link: null,
            shop: LedgerStep._(
              scope,
              page,
              '只看第${index + 1}家',
              shop: shop.name,
            ),
          ),
        for (final (index, row) in page.entries.indexed)
          (
            name: page.query.party?.isNotEmpty == true
                ? row.date ?? '日期未知'
                : row.displayName,
            detail: page.query.party?.isNotEmpty == true
                ? row.meal == null
                      ? null
                      : DateFormatter.mealTimeToDisplayName(row.meal)
                : row.date ?? '日期未知',
            // A filtered card already gives the state of the whole group.
            linked: page.query.linked == null && page.query.relatedTo == null
                ? row.related.isNotEmpty
                : null,
            cents: row.cents,
            link: links[index],
            shop: null,
          ),
      ]),
      previous = page.offset == 0
          ? null
          : LedgerStep._(scope, page, '上一页', delta: -1),
      next = page.next == null
          ? null
          : LedgerStep._(scope, page, '下一页', delta: 1);

  final String title;
  final int cents, count, shopCount, number, pages;
  final bool invoice;
  final List<LedgerLine> lines;
  final LedgerStep? previous, next;
}

class LedgerStep {
  LedgerStep._(this._scope, _Page page, this.text, {this._shop, int delta = 0})
    : _token = page.token,
      _revision = page.revision,
      _query = page.query,
      _date = page.asOf,
      _offset = page.offset + delta * _Page._size;

  final String text;
  final Object _scope, _token;
  final int _revision, _offset;
  final _Query _query;
  final DateTime _date;
  final String? _shop;
}

extension LedgerNavigation on LedgerReader {
  /// Run locally, even for a shop whose name happens to look like a command.
  Future<LedgerAnswer> follow(LedgerStep step) async {
    if (step._scope != _scope) return LedgerReader._stale;
    try {
      return await LedgerCoordinator.run(
        () async {
          beginTurn();
          final turn = _turn;
          if (step._scope != _scope) return LedgerReader._stale;
          final source = _last?.token == step._token
              ? _last
              : await (await _store).search(step._query, step._date);
          if (source == null ||
              turn != _turn ||
              step._scope != _scope ||
              step._revision != LedgerCoordinator.revision) {
            return LedgerReader._stale;
          }
          if (step._shop case final name?) {
            final shop = source.shops.where((s) => s.name == name).firstOrNull;
            return _present(shop == null ? null : source.forShop(shop));
          }
          final size = source.grouped
              ? source.shops.length
              : source.rows.length;
          return _present(
            step._offset >= size ? null : _Page._at(source, step._offset),
          );
        },
        generation: _ledgerGeneration,
        revision: step._revision,
      );
    } on LedgerChanged {
      return LedgerReader._stale;
    }
  }
}
