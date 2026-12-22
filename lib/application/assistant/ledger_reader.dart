import 'dart:async';
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart'
    show Tool, ToolParameterMode;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:sqflite/sqflite.dart' show Database;
import 'package:uuid/uuid.dart';

import '../../core/utils/date_formatter.dart';
import '../../data/datasources/database/database_helper.dart';
import '../../data/datasources/database/invoice_order_relation_table.dart';
import '../../data/datasources/database/invoice_table.dart';
import '../../data/datasources/database/order_table.dart';
import '../../data/models/invoice.dart';
import '../../data/models/order.dart';
import '../../data/services/ledger_coordinator.dart';
import 'pairing.dart' show normalizeParty;
import 'read_agent.dart';

part 'ledger_listing.dart';
part 'ledger_store.dart';
part 'ledger_tools.dart';

String _money(int cents) => DateFormatter.formatAmount(cents / 100);

class LedgerLink {
  const LedgerLink(this.label, this._resolve);
  final String label;
  final Future<String?> Function() _resolve;
  Future<String?> route() => _resolve();
}

class LedgerAnswer {
  const LedgerAnswer(this.text, [this.links = const [], this.listing]);
  final LedgerListing? listing;
  final String text;
  final List<LedgerLink> links;
}

/// Session-local read access. The user can refer back to the last visible
/// page. A model receives new opaque handles for each approved turn only.
class LedgerReader {
  LedgerReader({this._database, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Database? _database;
  final DateTime Function() _clock;
  Future<_Store> get _store async =>
      _Store(_database ?? await DatabaseHelper().database);

  Object _scope = Object();
  _Page? _last;
  int _ledgerGeneration = LedgerCoordinator.generation;
  _Turn? _active;
  _Turn get _turn {
    if (_ledgerGeneration != LedgerCoordinator.generation) clear();
    return _active ??= _Turn(_clock());
  }

  List<LedgerLink> get links => List.unmodifiable(_turn.links.values);
  List<Tool> get tools => _tools(_turn);

  void beginTurn({bool stageResults = false}) {
    if (_ledgerGeneration != LedgerCoordinator.generation) clear();
    _active = _Turn(_clock(), stageResults: stageResults);
  }

  /// A failed or cancelled model request must not change the page referred
  /// to by a subsequent "打开第一笔". Only publish results shown to the user.
  List<LedgerAnswer> publishResults() {
    final turn = _turn;
    if (!turn.stageResults) return const [];
    if (turn.latest case final page?) _last = page;
    return List.unmodifiable(turn.reports);
  }

  void clear() {
    _scope = Object();
    _last = null;
    _ledgerGeneration = LedgerCoordinator.generation;
    _active = null;
  }

  LedgerLink _link(_Entry row) {
    final scope = _scope;
    return LedgerLink(row.label, () async {
      try {
        if (scope != _scope ||
            !await LedgerCoordinator.run(
              () async => (await _store).current(row),
              generation: _ledgerGeneration,
            ) ||
            scope != _scope) {
          return null;
        }
        return row.invoice ? '/invoices/${row.id}' : '/orders/${row.id}';
      } catch (_) {
        return null;
      }
    });
  }

  void _display(_Page page) {
    if (_turn.stageResults) {
      _turn.latest = page;
    } else {
      _last = page;
    }
    for (final row in page.entries) {
      _turn.links[(row.invoice, row.id)] = _link(row);
    }
  }

  static const _stale = LedgerAnswer('原记录或关联已变化，请重新查询。');
  static const _missing = LedgerAnswer('上一页结果中没有这一项，请先查找对应的订单或发票。');

  LedgerAnswer _present(_Page? page) {
    if (page == null) return _stale;
    _display(page);
    final query = page.query;
    final invoice = query.kind == _Kind.invoices;
    final name = invoice ? '发票' : '订单';
    final unit = invoice ? '张' : '笔';
    final period = switch (query.period) {
      'month' => '本月',
      'last_month' => '上月',
      'today' => '今天',
      'year' => '今年',
      'yesterday' => '昨天',
      _ => '',
    };
    final status = switch (query.linked) {
      true => '已关联',
      false => '未关联',
      null => '',
    };
    final origin = query.relatedTo;
    final scope = [
      if (origin != null)
        '${origin.invoice ? '发票' : '订单'} #${origin.id} 关联的$name'
      else
        '$period${query.party ?? ''}$status$name',
      if (query.minCents case final min?) '≥ ${_money(min)}',
      if (query.maxCents case final max?) '≤ ${_money(max)}',
    ].join(' · ');
    if (page.rows.isEmpty) return LedgerAnswer('没有查到$scope。');
    final lines = [
      '$scope共 ${page.rows.length} $unit，合计 ${_money(page.cents)}。'
          '${page.grouped ? '共 ${page.shops.length} 家店，按实付总额排序。' : ''}',
      if (page.offset != 0) '第 ${page.offset ~/ _Page._size + 1} 页',
      for (final (i, shop) in page.groups.indexed)
        '${i + 1}. ${shop.name.isEmpty ? '未命名店铺' : shop.name} · ${shop.rows.length} 笔 · ${_money(shop.cents)}',
      for (final (i, row) in page.entries.indexed)
        '${i + 1}. ${row.label} · ${row.related.isEmpty ? '未关联' : '已关联'}',
      if (page.grouped) '说「只看第一家」查看明细。',
      if (page.next != null) '说「下一页」继续查看。',
    ];
    // A model can request several pages in one turn. Resolve each card
    // against its own rows rather than the accumulated links of that turn.
    final routes = List<LedgerLink>.unmodifiable([
      for (final row in page.entries) _turn.links[(row.invoice, row.id)]!,
    ]);
    return LedgerAnswer(
      lines.join('\n'),
      routes,
      LedgerListing._(_scope, page, scope, routes),
    );
  }

  Future<LedgerAnswer> _search(_Query query) async {
    final turn = _turn;
    final page = await (await _store).search(query, turn.now);
    return turn == _turn ? _present(page) : _stale;
  }

  Future<LedgerAnswer> _history(String seller) async {
    if (seller.trim().isEmpty) return const LedgerAnswer('这张发票没有销售方名称，无法查询历史。');
    final turn = _turn;
    final history = await (await _store).history(seller);
    if (turn != _turn) return _stale;
    return LedgerAnswer(
      [
        '$seller 有 ${history.count} 张已关联发票。同店合开只计一张。',
        for (final entry in history.shops.take(_Page._size))
          '${entry.key} · ${entry.value} 张',
        if (history.shops.length > _Page._size)
          '共 ${history.shops.length} 家店，仅显示前 ${_Page._size} 家。',
        if (history.ambiguous > 0) '另有 ${history.ambiguous} 张涉及多店或店名不明，未计入各店。',
        if (history.count > 0) '历史关联仅供参考，请核对实际门店。',
      ].join('\n'),
    );
  }

  Future<LedgerAnswer> _follow(RegExpMatch match) async {
    final ordinal = match[1]!;
    final index = (int.tryParse(ordinal) ?? '零一二三四五六七八九十'.indexOf(ordinal)) - 1;
    final page = _last;
    if (page == null || index < 0) return _missing;
    final unit = match[2]!;
    final request = match[3];
    if (unit == '家') {
      final shop = page.groups.elementAtOrNull(index);
      return shop == null || request != null
          ? _missing
          : _present(page.forShop(shop));
    }
    final row = page.entries.elementAtOrNull(index);
    if (row == null || row.invoice != (unit == '张')) return _missing;
    if (request != null && request.contains('关联')) {
      return _search(
        _Query(row.invoice ? _Kind.orders : _Kind.invoices, relatedTo: row),
      );
    }
    final turn = _turn;
    if (!await (await _store).current(row) || turn != _turn) return _stale;
    if (request != null) return row.invoice ? _history(row.name) : _missing;
    _turn.links[(row.invoice, row.id)] = _link(row);
    final routes = links;
    // A single detail must not renumber or replace the previous result page.
    final item = _Page(
      _Query(row.invoice ? _Kind.invoices : _Kind.orders),
      [row],
      page.asOf,
      page.revision,
    );
    return LedgerAnswer(
      '${row.label}。点按下方记录查看详情。',
      routes,
      LedgerListing._(
        _scope,
        item,
        '第$ordinal$unit${row.invoice ? '发票' : '订单'}',
        routes,
      ),
    );
  }

  /// Only accept complete, deterministic read commands. A failed local lookup
  /// must not be reinterpreted as consent to a model request.
  Future<LedgerAnswer?> ask(String text) async {
    try {
      return await LedgerCoordinator.run(
        () => _ask(text),
        generation: LedgerCoordinator.generation,
      );
    } on LedgerChanged {
      return _stale;
    }
  }

  Future<LedgerAnswer?> _ask(String text) async {
    beginTurn();
    final read = _parse(text);
    return read == null ? null : await read(this);
  }

  /// Only parse the request. Selection, paging and database access must wait
  /// until the user sends the message.
  static bool recognizes(String text) => _parse(text) != null;

  static FutureOr<LedgerAnswer> Function(LedgerReader)? _parse(String text) {
    final input = text
        .trim()
        .replaceFirst(RegExp(r'[。？?！!]+$'), '')
        .replaceFirst(
          RegExp(r'^(?:请)?(?:帮我)?(?:查询|查找|查一下|查查|查看|先看看?|只看|看看|统计|列出|查)?'),
          '',
        )
        .trim();
    final compact = input.replaceAll(RegExp(r'\s+'), '');
    if (compact == '上一页') {
      return (reader) {
        final page = reader._last;
        if (page == null || page.offset == 0) {
          return const LedgerAnswer('没有上一页了。');
        }
        return reader._present(_Page._at(page, page.offset - _Page._size));
      };
    }
    if (compact == '下一页') {
      return (reader) {
        final next = reader._last?.next;
        return next == null
            ? const LedgerAnswer('没有下一页了。')
            : reader._present(next);
      };
    }
    if (RegExp(r'^(?:刷新|重新查询|现在还有(?:几笔|几张|多少))$').hasMatch(compact)) {
      return (reader) {
        final query = reader._last?.query;
        return query == null ? _missing : reader._search(query);
      };
    }
    final follow = RegExp(
      r'^(?:只看|打开|看)?第([一二三四五六七八九十]|\d{1,2})(家|笔|张)(?:店铺?|订单|发票)?(?:的)?(关联(?:了哪些|的)?(?:订单|发票)?|销售(?:方)?历史)?$',
    ).firstMatch(compact);
    if (follow != null) return (reader) => reader._follow(follow);
    final history = RegExp(
      r'^销售方[「“"](.{1,100})[」”"]的?(?:关联)?历史$',
    ).firstMatch(input);
    if (history != null) return (reader) => reader._history(history[1]!);
    final byNumber = RegExp(
      r'^(订单|发票)(?:号|号码|编号)[：:]?([a-zA-Z0-9_-]{1,80})$',
    ).firstMatch(compact);
    if (byNumber != null) {
      return (reader) => reader._search(
        _Query(
          byNumber[1] == '订单' ? _Kind.orders : _Kind.invoices,
          number: byNumber[2],
        ),
      );
    }
    final byName = RegExp(r'^[「“"](.{1,100})[」”"]的?(订单|发票)$').firstMatch(input);
    if (byName != null) {
      return (reader) => reader._search(
        _Query(
          byName[2] == '订单' ? _Kind.orders : _Kind.invoices,
          party: byName[1]!.trim(),
        ),
      );
    }
    final range = RegExp(
      r'^(本月|这个月|上月|上个月|今天|今日|昨天|今年|全部|所有)的?',
    ).firstMatch(compact);
    final subject = compact.substring(range?.end ?? 0);
    final period = switch (range?[1]) {
      '本月' || '这个月' => 'month',
      '上月' || '上个月' => 'last_month',
      '今日' || '今天' => 'today',
      '昨天' => 'yesterday',
      '今年' => 'year',
      _ => 'all',
    };
    // A question about payments and one about invoice face values are
    // distinct. Do not infer either from a mixed or incomplete command.
    if (RegExp(
      r'^(?:(?:订单的?)?(?:总共|一共|合计)?(?:实付(?:了|金额|总额)?|花了)(?:是多少|多少|多少钱|是多少钱)|(?:订单的?)?实付(?:总额|金额)|有?(?:几|多少)笔订单)$',
    ).hasMatch(subject)) {
      return (reader) => reader._search(_Query(_Kind.orders, period: period));
    }
    if (RegExp(
      r'^(?:开票(?:金额|总额)(?:是?多少(?:钱)?)?|开了多少钱的发票|有?(?:几|多少)张发票)$',
    ).hasMatch(subject)) {
      return (reader) => reader._search(_Query(_Kind.invoices, period: period));
    }
    final query = RegExp(
      r'^(?:还?有(?:几|多少)(?:笔|张)?)?的?(未关联|待关联|已关联|未开票)?的?(订单|发票)?的?(?:有哪些|有多少(?:笔|张)?|有几(?:笔|张)|总额|金额|合计|(?:一共|共|合计|总额是?|金额是?)?多少(?:钱)?|有吗)?$',
    ).firstMatch(subject);
    if (query == null || query[1] == null && query[2] == null) return null;
    final linked = switch (query[1]) {
      '已关联' => true,
      null => null,
      _ => false,
    };
    final kind = query[2] == '发票'
        ? _Kind.invoices
        : linked == false
        ? _Kind.shops
        : _Kind.orders;
    return (reader) =>
        reader._search(_Query(kind, linked: linked, period: period));
  }
}
