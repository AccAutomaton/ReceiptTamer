part of 'ledger_reader.dart';

typedef _Json = Map<String, dynamic>;

const _invalidRequest = {'error': 'invalid_request'};
const _staleReference = {'error': 'stale_reference'};
const _reference = {'type': 'string'};
const _amount = {'type': 'integer', 'minimum': 0, 'maximum': 999999999};
const _pageParameters = {
  'period': {
    'type': 'string',
    'enum': ['all', 'today', 'yesterday', 'month', 'last_month', 'year'],
  },
  'page_ref': _reference,
};
const _searchParameters = {
  ..._pageParameters,
  'linked': {
    'type': 'string',
    'enum': ['all', 'linked', 'unlinked'],
  },
  'min_cents': _amount,
  'max_cents': _amount,
};

class _Turn {
  _Turn(this.now, {this.stageResults = false});
  final bool stageResults;
  _Page? latest;
  final reports = <LedgerAnswer>[];
  final DateTime now;
  final links = <(bool, int), LedgerLink>{};
  final pages = <String, _Page>{};
  final shops = <String, _Page>{};
  final records = <String, _Entry>{};

  String bind<T>(Map<String, T> refs, T value) {
    final ref = const Uuid().v4().replaceAll('-', '').substring(0, 12);
    refs[ref] = value;
    return ref;
  }
}

extension _AgentTools on LedgerReader {
  List<Tool> _tools(_Turn turn) {
    Tool tool(
      String name,
      String description,
      Future<_Json> Function(_Json args) run, [
      _Json? properties,
    ]) {
      final parameters = {
        'type': 'object',
        'additionalProperties': false,
        'properties': properties ?? const {'ref': _reference},
        'required': <String>[if (properties == null) 'ref'],
      };
      return Tool(
        parameterMode: ToolParameterMode.object,
        name: name,
        description: description,
        parameters: parameters,
        executable: (Map<String, dynamic> args) async {
          if (_turn != turn) return _staleReference;
          if (!validToolArguments(parameters, args)) return _invalidRequest;
          try {
            final result = await LedgerCoordinator.run(
              () async => turn == _turn ? await run(args) : _staleReference,
              generation: _ledgerGeneration,
            );
            return turn == _turn ? result : _staleReference;
          } catch (_) {
            // Never relay database errors, filenames, or user-authored text.
            return const {'error': 'lookup_failed'};
          }
        },
      );
    }

    return [
      tool(
        'orders_search',
        '查订单，金额单位分，合计含全部命中。可单独传 shop_ref 查本轮未关联店铺或 page_ref 翻页。',
        (args) => _lookup(turn, _Kind.orders, args),
        const {..._searchParameters, 'shop_ref': _reference},
      ),
      tool(
        'invoices_search',
        '查发票，金额单位分，合计含全部命中。翻页只传 page_ref。',
        (args) => _lookup(turn, _Kind.invoices, args),
        _searchParameters,
      ),
      tool(
        'orders_unlinked_summary',
        '按店汇总未关联订单，按实付合计降序，单位分。翻页只传 page_ref。',
        (args) => _lookup(turn, _Kind.shops, args),
        _pageParameters,
      ),
      for (final entry in const {
        'record_get': '用本轮记录 ref 核对单据摘要，金额单位分。',
        'relations_get': '用本轮记录 ref 查其关联的发票或订单，下一页用相应的搜索工具。',
        'seller_history_get': '用本轮发票 ref 查同销售方已关联的历史，按店计票数，多店或未知店另列，仅作参考。',
        'screen_open': '用本轮记录 ref 提供本机详情入口，由用户点按打开。',
      }.entries)
        tool(
          entry.key,
          entry.value,
          (args) => _inspect(turn, entry.key, args['ref'] as String),
        ),
    ];
  }

  Future<_Json> _lookup(_Turn turn, _Kind kind, _Json args) async {
    if (args.containsKey('page_ref') || args.containsKey('shop_ref')) {
      if (args.length != 1) return _invalidRequest;
      final page = turn.pages[args['page_ref']] ?? turn.shops[args['shop_ref']];
      if (page == null || page.query.kind != kind) return _staleReference;
      return _wirePage(turn, page);
    }
    final min = args['min_cents'] as int?;
    final max = args['max_cents'] as int?;
    if (min != null && max != null && min > max) return _invalidRequest;
    final query = _Query(
      kind,
      period: args['period'] ?? 'all',
      linked: kind == _Kind.shops
          ? false
          : switch (args['linked']) {
              'linked' => true,
              'unlinked' => false,
              _ => null,
            },
      minCents: min,
      maxCents: max,
    );
    return _wirePage(turn, await (await _store).search(query, turn.now));
  }

  Future<_Json> _inspect(_Turn turn, String action, String ref) async {
    final row = turn.records[ref];
    if (row == null) return _staleReference;
    final store = await _store;
    if (action == 'relations_get') {
      final query = _Query(
        row.invoice ? _Kind.orders : _Kind.invoices,
        relatedTo: row,
      );
      return _wirePage(turn, await store.search(query, turn.now));
    }
    if (!await store.current(row) || _turn != turn) return _staleReference;
    if (action == 'seller_history_get') {
      if (!row.invoice || row.name.isEmpty) return _invalidRequest;
      final history = await store.history(row.name);
      return {
        'invoice_count': history.count,
        'mixed_or_unknown': history.ambiguous,
        'shop_count': history.shops.length,
        'top_counts': [
          for (final shop in history.shops.take(_Page._size)) shop.value,
        ],
      };
    }
    turn.links[(row.invoice, row.id)] = _link(row);
    return action == 'screen_open'
        ? {'ref': ref, 'tap_required': true}
        : _wireRow(row, ref);
  }

  _Json _wireRow(_Entry row, String ref) => {
    'ref': ref,
    'kind': row.invoice ? 'invoice' : 'order',
    'date': row.date,
    'amount_cents': row.cents,
    'related_count': row.related.length,
  };

  _Json _wirePage(_Turn turn, _Page? page) {
    if (turn != _turn || page == null) return _staleReference;
    if (turn.stageResults) {
      turn.reports.add(_present(page));
    } else {
      _display(page);
    }
    return {
      'count': page.rows.length,
      'total_cents': page.cents,
      if (page.grouped) ...{
        'shop_count': page.shops.length,
        'shops': [
          for (final shop in page.groups)
            {
              'shop_ref': turn.bind(turn.shops, page.forShop(shop)),
              'count': shop.rows.length,
              'total_cents': shop.cents,
            },
        ],
      } else
        'records': [
          for (final row in page.entries)
            _wireRow(row, turn.bind(turn.records, row)),
        ],
      if (page.next case final next?)
        'next_page_ref': turn.bind(turn.pages, next),
    };
  }
}
