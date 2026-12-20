import 'package:flutter/rendering.dart'
    show RenderSliver, RenderSliverMultiBoxAdaptor;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/ledger_page.dart';
import 'package:receipt_tamer/presentation/providers/ledger_data_revision_provider.dart';
import 'package:receipt_tamer/presentation/widgets/order/month_fast_scroll_bar.dart';

import 'empty_state.dart';
import 'glass_navigation_bar.dart';
import 'ledger_filters.dart';
import 'ledger_month_sheet.dart';
import 'scroll_edge_fog.dart';

// A home shortcut explicitly asks for all records. Switching tabs does not.
final _openAll = Provider.family<Object, MainDestination>((_, _) => Object());

void openFullLedger(BuildContext context, MainDestination destination) {
  assert(
    destination == MainDestination.orders ||
        destination == MainDestination.invoices,
  );
  ProviderScope.containerOf(
    context,
    listen: false,
  ).invalidate(_openAll(destination));
  context.go(destination.path);
}

/// A query belongs to one visible ledger. Writes and other screens can refresh
/// shared providers without overwriting its search or list of matches.
class LedgerList<T> extends ConsumerStatefulWidget {
  const LedgerList({
    super.key,
    required this.source,
    required this.invoice,
    required this.title,
    required this.onAdd,
    required this.load,
    required this.date,
    required this.amount,
    required this.linked,
    required this.row,
    this.scoped = false,
  });

  final Object source;
  final bool invoice;
  final String title;
  final VoidCallback onAdd;
  final Future<List<T>> Function(LedgerFilter filter) load;
  final DateTime? Function(T) date;
  final double Function(T) amount;
  final bool Function(T) linked;
  final Widget Function(BuildContext, T) row;
  final bool scoped;

  @override
  ConsumerState<LedgerList<T>> createState() => _LedgerListState<T>();
}

class _MonthAnchor {
  final section = GlobalKey();
  final rows = GlobalKey();

  // A few rows above the viewport may still be in the sliver cache. Also
  // skip a row when only its reference number peeks below the sticky
  // header. Its midpoint tracks the date even when the title wraps.
  int? get firstReadableRow {
    final list = rows.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor ||
        list.geometry?.visible != true) {
      return null;
    }
    final top = list.constraints.scrollOffset + list.constraints.overlap;
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      final offset = list.childScrollOffset(row);
      if (offset != null && offset + row.size.height / 2 > top) {
        return list.indexOf(row);
      }
    }
    return null;
  }
}

typedef _LedgerPosition = ({int index, int? day});

class _LedgerListState<T> extends ConsumerState<LedgerList<T>> {
  final _scroll = ScrollController();
  final _visible = ValueNotifier<_LedgerPosition>((index: 0, day: null));
  bool _scrubbing = false;
  bool _monthUpdatePending = false;
  final _anchors = <DateTime?, _MonthAnchor>{};
  Map<DateTime?, List<T>> _groups = {};
  LedgerFilter _filter = const LedgerFilter.all();
  LedgerCounts? _counts;
  int? _countsRevision;
  int _loadId = 0;
  int _jumpId = 0;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scheduleMonthUpdate);
    ref.listenManual(ledgerDataRevisionProvider, (_, _) => _reload());
    if (!widget.scoped) {
      final tab = widget.invoice
          ? MainDestination.invoices
          : MainDestination.orders;
      ref.listenManual(_openAll(tab), (_, _) {
        if (_filter.kind != LedgerFilterKind.all || _failed) {
          _apply(const LedgerFilter.all());
        } else if (_scroll.hasClients) {
          ++_jumpId;
          _scroll.jumpTo(0);
        }
      });
    }
    _reload();
  }

  @override
  void didUpdateWidget(covariant LedgerList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _countsRevision = null;
      _reload();
    }
  }

  @override
  void dispose() {
    _visible.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload({LedgerFilter? next}) async {
    final id = ++_loadId;
    ++_jumpId;
    final filter = next ?? _filter;
    final all = filter.kind == LedgerFilterKind.all;
    if (next != null && _scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _filter = filter;
      _loading = true;
      _failed = false;
      if (next != null) {
        _scrubbing = false;
        _groups = {};
      }
    });
    try {
      // Refresh global counts on ledger changes and pull-to-refresh. A simple
      // filter switch can reuse the counts from the same ledger revision.
      final revision = ref.read(ledgerDataRevisionProvider);
      var counts = revision == _countsRevision ? _counts : null;
      List<T>? rows;
      if (all || counts == null || next == null) {
        final full = await widget.load(const LedgerFilter.all());
        if (!mounted || id != _loadId) return;
        counts = (total: full.length, linked: full.where(widget.linked).length);
        if (all) rows = full;
      }
      rows ??= await widget.load(filter);
      if (!mounted || id != _loadId) return;
      final groups = _byMonth(rows);
      setState(() {
        _counts = counts;
        _countsRevision = revision;
        _loading = false;
        _groups = groups;
        _anchors.removeWhere((month, _) => !groups.containsKey(month));
      });
      _scheduleMonthUpdate();
    } catch (error, stackTrace) {
      if (!mounted || id != _loadId) return;
      logService.e(
        LogConfig.moduleUi,
        widget.invoice ? '加载发票列表失败' : '加载订单列表失败',
        error.runtimeType,
        stackTrace,
      );
      setState(() {
        _loading = false;
        _failed = true;
        _groups = {};
      });
    }
  }

  Map<DateTime?, List<T>> _byMonth(List<T> rows) {
    final dated = [for (final row in rows) (date: widget.date(row), row: row)];
    // Keep repository order for ties and never hide an undated legacy entry.
    final sorted = dated.indexed.toList()
      ..sort((a, b) {
        final first = a.$2.date;
        final second = b.$2.date;
        if (first == second) return a.$1.compareTo(b.$1);
        if (first == null) return 1;
        if (second == null) return -1;
        return second.compareTo(first);
      });
    final groups = <DateTime?, List<T>>{};
    for (final (_, item) in sorted) {
      final date = item.date;
      final key = date == null ? null : DateTime(date.year, date.month);
      (groups[key] ??= []).add(item.row);
    }
    return groups;
  }

  // Resolve actual sliver offsets after layout. Month rows vary in height with
  // the merchant, invoice number, screen width and the system type scale.
  void _scheduleMonthUpdate() {
    if (_monthUpdatePending) return;
    _monthUpdatePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _monthUpdatePending = false;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final months = _groups.keys;
      if (months.isEmpty || !position.hasContentDimensions) return;
      var current = 0;
      if (position.maxScrollExtent > 0 && position.extentAfter < 1) {
        current = months.length - 1;
      } else {
        final top = position.pixels + position.viewportDimension * .02 + 1;
        for (final (index, month) in months.indexed) {
          final sliver = _anchors[month]?.section.currentContext
              ?.findRenderObject();
          if (sliver is! RenderSliver || sliver.geometry == null) continue;
          if (sliver.constraints.precedingScrollExtent > top) break;
          current = index;
        }
      }
      int? day;
      if (_scrubbing) {
        // The last row may already be hidden under its heading as the
        // next month comes into view. Only inspect laid-out children.
        for (final (index, month) in months.indexed.skip(current).take(2)) {
          final row = _anchors[month]?.firstReadableRow;
          if (row == null) continue;
          current = index;
          final entries = _groups[month]!;
          if (month != null && row < entries.length) {
            day = widget.date(entries[row])?.day;
          }
          break;
        }
      }
      _visible.value = (index: current, day: day);
    });
  }

  Future<void> _jump(int index) async {
    final request = ++_jumpId;
    _visible.value = (index: index, day: null);
    await revealMonthAnchor(
      controller: _scroll,
      targetIndex: index,
      anchors: [
        for (final month in _groups.keys)
          _anchors.putIfAbsent(month, _MonthAnchor.new).section,
      ],
      itemCounts: [for (final rows in _groups.values) rows.length],
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      isCurrent: () => mounted && request == _jumpId,
    );
  }

  void _apply(LedgerFilter filter) => _reload(next: filter);

  @override
  Widget build(BuildContext context) {
    final showStrip =
        !widget.scoped &&
        (_filter.kind != LedgerFilterKind.all || (_counts?.total ?? 0) > 0);
    // In a short landscape window leave enough room between the top bar
    // and the floating navigation to actually inspect a ledger row.
    final media = MediaQuery.of(context);
    final inline = media.size.height - media.padding.vertical < 400;
    final inBar =
        inline &&
        showStrip &&
        media.size.height < 520 &&
        media.size.width - media.padding.horizontal >= 460;
    final filters = LedgerFilters(
      invoice: widget.invoice,
      counts: _counts,
      embedded: inBar,
      filter: _filter,
      onChanged: _apply,
    );
    final strip = showStrip
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: filters,
          )
        : null;
    return LedgerPage(
      toolbarFilters: inBar ? filters : null,
      title: widget.title,
      invoice: widget.invoice,
      scoped: widget.scoped,
      onSearch: () => filters.search(context),
      onFilter: () => filters.open(context),
      child: Column(
        children: [
          if (!inline && strip != null) strip,
          Expanded(child: _body(inline && !inBar ? strip : null)),
        ],
      ),
    );
  }

  Widget _empty() {
    final type = widget.invoice ? '发票' : '订单';
    if (_loading) return const Center(child: HyperProgress());
    if (_failed) {
      return EmptyState(
        icon: Icons.error_outline,
        title: '$type加载失败',
        actionLabel: '重试',
        onAction: _reload,
      );
    }
    if (_filter.kind != LedgerFilterKind.all) {
      return EmptyState(icon: Icons.filter_alt_off, title: '无匹配$type');
    }
    return widget.invoice
        ? EmptyInvoices(onAdd: widget.onAdd)
        : EmptyOrders(onAdd: widget.onAdd);
  }

  Widget _body(Widget? inlineFilters) {
    final clearance = GlassNavigationBar.scrollClearance(context);
    final months = _groups.keys.toList(growable: false);
    final list = CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      slivers: [
        if (inlineFilters != null) SliverToBoxAdapter(child: inlineFilters),
        if (widget.scoped && _groups.isNotEmpty)
          const SliverPadding(padding: EdgeInsets.only(top: 28)),
        for (final group in _groups.entries)
          _month(group.key, group.value, clearance),
        if (_groups.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: clearance),
              child: _empty(),
            ),
          )
        else
          SliverPadding(padding: EdgeInsets.only(bottom: clearance)),
      ],
    );
    return HyperRefresh(
      onRefresh: _reload,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ScrollEdgeFog(
            fadeTopToTransparent: true,
            topHeight: ledgerMonthFadeSafeTop,
            showBottom: false,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _scheduleMonthUpdate();
                return false;
              },
              child: Listener(
                onPointerDown: (_) => ++_jumpId,
                onPointerSignal: (_) => ++_jumpId,
                child: widget.scoped ? list : LedgerViewportClip(child: list),
              ),
            ),
          ),
          if (months.isNotEmpty)
            Positioned.fill(
              bottom: clearance,
              child: ValueListenableBuilder<_LedgerPosition>(
                valueListenable: _visible,
                builder: (_, position, _) => MonthFastScrollBar(
                  controller: _scroll,
                  visibleIndex: position.index,
                  visibleDay: position.day,
                  months: months,
                  onScrubbing: (active) {
                    _scrubbing = active;
                    if (active) {
                      ++_jumpId;
                      _scheduleMonthUpdate();
                    }
                  },
                  onJumpToIndex: _jump,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _month(DateTime? date, List<T> rows, double clearance) {
    final anchor = _anchors.putIfAbsent(date, _MonthAnchor.new);
    return LedgerMonthSheetSliver(
      key: anchor.section,
      rowsKey: anchor.rows,
      bottomClearance: clearance,
      monthLabel: date == null ? '日期不详' : '${date.year} 年 ${date.month} 月',
      summary: '${rows.length} ${widget.invoice ? '张' : '笔'}',
      totalLabel: '合计',
      totalAmount: DateFormatter.formatAmount(
        rows.fold<double>(0, (sum, row) => sum + widget.amount(row)),
      ),
      entryCount: rows.length,
      entryBuilder: (context, index) => widget.row(context, rows[index]),
    );
  }
}
