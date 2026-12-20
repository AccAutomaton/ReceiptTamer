import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';

import 'date_range_picker.dart';
import 'glass_bottom_sheet.dart';
import 'glass_search_dialog.dart';
import 'ledger_month_sheet.dart';

typedef LedgerCounts = ({int total, int linked});

enum LedgerFilterKind {
  all,
  unlinked,
  linked,
  today,
  currentMonth,
  months,
  search,
}

class LedgerFilter {
  const LedgerFilter(this.kind, {this.keyword, this.months});
  const LedgerFilter.all() : this(LedgerFilterKind.all);

  final LedgerFilterKind kind;
  final String? keyword;
  final LedgerDateRange? months;

  String get monthLabel {
    final range = months;
    if (range == null) return '月份';
    final start = range.startDate;
    final end = range.endDate;
    final left = '${start.year}.${start.month.toString().padLeft(2, '0')}';
    if (start.year == end.year && start.month == end.month) return left;
    final right = end.month.toString().padLeft(2, '0');
    return start.year == end.year ? '$left–$right' : '$left–${end.year}.$right';
  }
}

class LedgerFilters extends StatelessWidget {
  const LedgerFilters({
    this.embedded = false,
    super.key,
    required this.invoice,
    required this.counts,
    required this.filter,
    required this.onChanged,
  });

  final bool invoice;
  final LedgerCounts? counts;
  final bool embedded;
  final LedgerFilter filter;
  final ValueChanged<LedgerFilter> onChanged;

  String get _type => invoice ? '发票' : '订单';
  String get _key => invoice ? 'invoice' : 'order';
  void _clear() => onChanged(const LedgerFilter.all());

  Future<void> search(BuildContext context) async {
    final query = await showGlassSearchDialog(
      context: context,
      title: '搜索$_type',
      hint: invoice ? '销售方或发票号' : '店铺或订单号',
      initialValue: filter.keyword ?? '',
    );
    if (query == null || !context.mounted) return;
    if (query.isEmpty) {
      _clear();
    } else {
      onChanged(LedgerFilter(LedgerFilterKind.search, keyword: query));
    }
  }

  Future<void> _months(BuildContext context) async {
    final range = await LedgerRangePicker.months(
      context,
      initialStartMonth: filter.months?.startDate,
      initialEndMonth: filter.months?.endDate,
    );
    if (range != null && context.mounted) {
      onChanged(LedgerFilter(LedgerFilterKind.months, months: range));
    }
  }

  Future<void> open(BuildContext context) async {
    final target = invoice ? '订单' : '发票';
    final stats = counts;
    final result = await showGlassContentBottomSheet<LedgerFilterKind>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (context) {
        Widget option(
          LedgerFilterKind kind,
          IconData icon,
          String label, [
          int? count,
        ]) {
          final active = kind == filter.kind;
          return HyperPreference(
            selected: active,
            leading: HyperIcon(icon),
            title: Text(label),
            trailing: active
                ? HyperIcon(
                    Icons.check,
                    color: Theme.of(context).colorScheme.primary,
                  )
                : count == null
                ? null
                : Text('$count'),
            onTap: () => Navigator.pop(context, kind),
          );
        }

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '筛选$_type',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                option(
                  LedgerFilterKind.all,
                  Icons.list,
                  '全部$_type',
                  stats?.total,
                ),
                option(LedgerFilterKind.today, Icons.today, '今日$_type'),
                option(
                  LedgerFilterKind.currentMonth,
                  Icons.calendar_month,
                  '本月$_type',
                ),
                option(LedgerFilterKind.months, Icons.date_range, '按月份范围'),
                option(
                  LedgerFilterKind.unlinked,
                  Icons.link_off,
                  '未关联$target',
                  stats == null ? null : stats.total - stats.linked,
                ),
                option(
                  LedgerFilterKind.linked,
                  Icons.link,
                  '已关联$target',
                  stats?.linked,
                ),
              ],
            ),
          ),
        );
      },
    );
    if (result == null || !context.mounted) return;
    if (result == LedgerFilterKind.months) {
      await _months(context);
    } else if (result == LedgerFilterKind.currentMonth) {
      final now = DateTime.now();
      onChanged(
        LedgerFilter(
          result,
          months: LedgerDateRange(
            startDate: DateTime(now.year, now.month),
            endDate: DateTime(now.year, now.month + 1, 0),
          ),
        ),
      );
    } else {
      onChanged(LedgerFilter(result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = counts;
    final kind = filter.kind;
    final isMonth = filter.months != null;
    String label(String title, int? n) => n == null ? title : '$title $n';
    LedgerFilterChip relation(
      String name,
      int? count,
      LedgerFilterKind relation,
    ) {
      final active = kind == relation;
      return LedgerFilterChip(
        label: label(name, count),
        semanticLabel: active ? '清除筛选：$name' : null,
        selected: active,
        onPressed: active ? _clear : () => onChanged(LedgerFilter(relation)),
      );
    }

    return LedgerFilterStrip(
      externalMenu: embedded,
      onMore: () => open(context),
      children: [
        LedgerFilterChip(
          label: label('全部', stats?.total),
          selected: kind == LedgerFilterKind.all,
          onPressed: _clear,
        ),
        if (kind == LedgerFilterKind.today)
          LedgerFilterChip(
            key: ValueKey('$_key-active-today-filter'),
            label: '今日',
            semanticLabel: '清除筛选：今日',
            icon: Icons.close,
            selected: true,
            onPressed: _clear,
          ),
        if (filter.keyword != null)
          LedgerFilterChip(
            key: ValueKey('$_key-active-search-filter'),
            label: '搜索：${filter.keyword}',
            semanticLabel: '清除筛选：搜索 ${filter.keyword}',
            icon: Icons.close,
            selected: true,
            onPressed: _clear,
          ),
        relation(
          '未关联',
          stats == null ? null : stats.total - stats.linked,
          LedgerFilterKind.unlinked,
        ),
        relation('已关联', stats?.linked, LedgerFilterKind.linked),
        LedgerFilterChip(
          label: filter.monthLabel,
          semanticLabel: isMonth ? '清除筛选：${filter.monthLabel}' : null,
          icon: isMonth ? Icons.close : Icons.calendar_month,
          selected: isMonth,
          onPressed: isMonth ? _clear : () => _months(context),
        ),
      ],
    );
  }
}
