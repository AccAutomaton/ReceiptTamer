part of 'ledger_reader.dart';

enum _Kind { orders, invoices, shops }

class _Query {
  const _Query(
    this.kind, {
    this.period = 'all',
    this.linked,
    this.minCents,
    this.maxCents,
    this.party,
    this.number,
    this.relatedTo,
  });

  final _Kind kind;
  final String period;
  final bool? linked;
  final int? minCents, maxCents;
  final String? party, number;
  final _Entry? relatedTo;

  _Query forShop(String name) =>
      _Query(_Kind.orders, linked: false, period: period, party: name);

  (DateTime?, DateTime?) range(DateTime now) {
    final y = now.year, m = now.month, d = now.day;
    return switch (period) {
      'today' => (DateTime(y, m, d), DateTime(y, m, d)),
      'yesterday' => (DateTime(y, m, d - 1), DateTime(y, m, d - 1)),
      'month' => (DateTime(y, m), DateTime(y, m + 1, 0)),
      'last_month' => (DateTime(y, m - 1), DateTime(y, m, 0)),
      'year' => (DateTime(y), DateTime(y + 1, 1, 0)),
      _ => (null, null),
    };
  }
}

// Keep local display fields and a fingerprint, not the document number or path.
class _Entry {
  _Entry(
    this.invoice,
    this.id,
    String name,
    double amount,
    String? date,
    String createdAt,
    Map<String, dynamic> persisted,
    Set<int>? related, {
    this.meal,
  }) : name = name.trim(),
       cents = (amount * 100).round(),
       date = DateFormatter.resolveLedgerDate(
         businessDate: date,
         createdAt: createdAt,
       )?.toIso8601String().substring(0, 10),
       _stamp = sha256.convert(utf8.encode(jsonEncode(persisted))),
       related = related ?? const {};

  factory _Entry.fromOrder(Order row, Set<int>? related) => _Entry(
    false,
    row.id!,
    row.shopName,
    row.amount,
    row.orderDate,
    row.createdAt,
    row.toJson(),
    related,
    meal: DateFormatter.mealTimeFromString(row.mealTime),
  );
  factory _Entry.fromInvoice(Invoice row, Set<int>? related) => _Entry(
    true,
    row.id!,
    row.sellerName,
    row.totalAmount,
    row.invoiceDate,
    row.createdAt,
    row.toJson(),
    related,
  );

  final bool invoice;
  final int id, cents;
  final String name;
  final String? date;
  final MealTime? meal;
  final Set<int> related;
  final Digest _stamp;

  String get displayName => name.isEmpty ? (invoice ? '未知销售方' : '未命名店铺') : name;
  String get label => '${date ?? '日期未知'} · $displayName · ${_money(cents)}';
  bool matches(_Entry? other) =>
      other != null &&
      _stamp == other._stamp &&
      setEquals(related, other.related);
}

int _sum(Iterable<_Entry> rows) => rows.fold(0, (sum, row) => sum + row.cents);

class _Shop {
  _Shop(this.name, this.rows) : cents = _sum(rows);
  final String name;
  final List<_Entry> rows;
  final int cents;
}

List<_Shop> _group(List<_Entry> rows) {
  final grouped = <String, List<_Entry>>{};
  for (final row in rows) {
    (grouped[row.name] ??= []).add(row);
  }
  final shops = grouped.entries.map((e) => _Shop(e.key, e.value)).toList();
  shops.sort((a, b) {
    if (a.cents != b.cents) return b.cents.compareTo(a.cents);
    if (a.rows.length != b.rows.length) {
      return b.rows.length.compareTo(a.rows.length);
    }
    return a.name.compareTo(b.name);
  });
  return shops;
}

/// Ordinals and cursors always refer to the displayed snapshot, even if the
/// database changes before a follow-up. Only an explicit refresh runs it again.
class _Page {
  _Page(this.query, this.rows, this.asOf, this.revision)
    : cents = _sum(rows),
      offset = 0,
      shops = query.kind == _Kind.shops ? _group(rows) : const [];
  _Page._at(_Page old, this.offset)
    : query = old.query,
      rows = old.rows,
      cents = old.cents,
      shops = old.shops,
      asOf = old.asOf,
      revision = old.revision;

  final DateTime asOf;
  final int revision;
  final Object token = Object();

  static const _size = 5;
  final _Query query;
  final int cents, offset;
  final List<_Entry> rows;
  final List<_Shop> shops;
  bool get grouped => query.kind == _Kind.shops;
  List<_Entry> get entries =>
      grouped ? const [] : rows.skip(offset).take(_size).toList();
  List<_Shop> get groups => shops.skip(offset).take(_size).toList();
  _Page? get next => offset + _size < (grouped ? shops.length : rows.length)
      ? _Page._at(this, offset + _size)
      : null;

  _Page forShop(_Shop shop) =>
      _Page(query.forShop(shop.name), shop.rows, asOf, revision);
}

class _SellerHistory {
  const _SellerHistory(this.count, this.ambiguous, this.shops);
  final int count, ambiguous;
  final List<MapEntry<String, int>> shops;
}

/// Only DAO reads are exposed to the assistant. Related rows are fetched in
/// batches so computing totals and history does not issue one query per row.
class _Store {
  _Store(Database database)
    : orders = OrderTable(database: database),
      invoices = InvoiceTable(database: database),
      relations = InvoiceOrderRelationTable(database: database);
  final OrderTable orders;
  final InvoiceTable invoices;
  final InvoiceOrderRelationTable relations;

  Future<_Page?> search(_Query query, DateTime now) async {
    final (start, end) = query.range(now);
    final source = query.relatedTo;
    if (source != null && !await current(source)) return null;
    final party = query.party, number = query.number;
    if (query.kind == _Kind.invoices) {
      final found = await invoices.search(
        startDate: start,
        endDate: end,
        orderId: source?.id,
        hasLinkedOrder: query.linked,
        minAmount: query.minCents == null ? null : query.minCents! / 100,
        maxAmount: query.maxCents == null ? null : query.maxCents! / 100,
        sellerName: party,
        invoiceNumber: number,
      );
      final records = found
          .where(
            (i) =>
                (party == null || i.sellerName.trim() == party) &&
                (number == null || i.invoiceNumber.trim() == number),
          )
          .toList();
      final links = await relations.getOrderIdsForInvoices(
        records.map((i) => i.id!).toList(),
      );
      final rows = [
        for (final i in records) _Entry.fromInvoice(i, links[i.id]),
      ];
      _sortByDate(rows);
      return _Page(query, rows, now, LedgerCoordinator.revision);
    }
    final found = source != null
        ? await orders.getByIds(source.related.toList())
        : await orders.search(
            startDate: start,
            endDate: end,
            hasLinkedInvoice: query.linked,
            minAmount: query.minCents == null ? null : query.minCents! / 100,
            maxAmount: query.maxCents == null ? null : query.maxCents! / 100,
            shopName: party,
            orderNumber: number,
          );
    final records = found
        .where(
          (o) =>
              (party == null || o.shopName.trim() == party) &&
              (number == null || o.orderNumber.trim() == number),
        )
        .toList();
    final links = await relations.getInvoiceIdsForOrders(
      records.map((o) => o.id!).toList(),
    );
    final rows = [for (final o in records) _Entry.fromOrder(o, links[o.id])];
    // Normal order searches already use the ledger's date / meal / id order.
    if (source != null) _sortByDate(rows);
    return _Page(query, rows, now, LedgerCoordinator.revision);
  }

  void _sortByDate(List<_Entry> rows) {
    rows.sort(
      (a, b) => a.date == b.date
          ? b.id.compareTo(a.id)
          : (b.date ?? '').compareTo(a.date ?? ''),
    );
  }

  Future<bool> current(_Entry original) async {
    final id = original.id;
    if (original.invoice) {
      final row = await invoices.getById(id);
      return row != null &&
          original.matches(
            _Entry.fromInvoice(
              row,
              (await relations.getOrderIdsForInvoices([id]))[id],
            ),
          );
    }
    final row = await orders.getById(id);
    return row != null &&
        original.matches(
          _Entry.fromOrder(
            row,
            (await relations.getInvoiceIdsForOrders([id]))[id],
          ),
        );
  }

  Future<_SellerHistory> history(String seller) async {
    final key = normalizeParty(seller);
    if (key.isEmpty) return const _SellerHistory(0, 0, []);
    final ids = (await invoices.search(hasLinkedOrder: true))
        .where((row) => normalizeParty(row.sellerName) == key)
        .map((row) => row.id!)
        .toList();
    final links = await relations.getOrderIdsForInvoices(ids);
    final related = await orders.getByIds(
      links.values.expand((ids) => ids).toSet().toList(),
    );
    final shops = {
      for (final row in related) row.id!: normalizeParty(row.shopName),
    };
    final counts = <String, int>{};
    var ambiguous = 0;
    // One invoice can cover many orders. Mixed/unknown shops are never votes.
    for (final id in ids) {
      final names =
          links[id]?.map((oid) => shops[oid] ?? '').toSet() ?? const <String>{};
      if (names.length != 1 || names.single.isEmpty) {
        ambiguous++;
      } else {
        counts.update(names.single, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final ranked = counts.entries.toList()
      ..sort(
        (a, b) => a.value == b.value
            ? a.key.compareTo(b.key)
            : b.value.compareTo(a.value),
      );
    return _SellerHistory(ids.length, ambiguous, ranked);
  }
}
