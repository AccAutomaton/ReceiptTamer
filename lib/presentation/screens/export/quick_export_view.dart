import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

import 'export_remark_field.dart';

/// The two quick PDF flows share their controls but keep independent queries,
/// selection snapshots and file validation in the owning screens.
class QuickExportView<T extends Enum> extends StatelessWidget {
  const QuickExportView({
    super.key,
    required this.material,
    required this.filters,
    required this.recordName,
    required this.filtered,
    required this.onRetry,
    required this.onReset,
    required this.onAdd,
    required this.failed,
    required this.loading,
    required this.exporting,
    required this.itemCount,
    required this.itemBuilder,
    required this.selection,
    required this.onSelectAll,
    required this.onInvert,
    required this.onClear,
    required this.onReview,
    required this.onExport,
    required this.remark,
    required this.onRemark,
    this.showTime = false,
    this.onToggleTime,
  });

  static bool splitLayout(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width >= 480 && size.height < 520;
  }

  final String material;
  final QuickExportFilters<T> filters;
  final String recordName;
  final bool filtered;
  final VoidCallback onRetry, onReset, onAdd;
  final bool failed;
  final bool loading, exporting;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ({int total, int count, int hidden, double amount, String unit})
  selection;
  final VoidCallback onSelectAll, onInvert, onClear, onReview, onExport;
  final String? remark;
  final ValueChanged<String?> onRemark;
  final bool showTime;
  final VoidCallback? onToggleTime;

  @override
  Widget build(BuildContext context) {
    // Scaffold consumes the keyboard inset before it builds its body.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final searching = keyboard > 0;
    final height = MediaQuery.sizeOf(context).height;
    final split = splitLayout(context);
    final hideBar =
        split &&
        searching &&
        ModalRoute.isCurrentOf(context) != false &&
        height - keyboard - MediaQuery.paddingOf(context).top < 158;
    return PopScope(
      canPop: !exporting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && exporting) AppNotice.info(context, '正在导出$material');
      },
      child: AbsorbPointer(
        absorbing: exporting,
        child: GlassPageScaffold(
          appBar: hideBar
              ? null
              : HyperBar(
                  compact: split && height < 380,
                  title: Text('$material导出'),
                  actions: [
                    if (split) ...[
                      filters.calendar,
                      SizedBox(width: 112, child: _remark()),
                    ],
                  ],
                ),
          body: LayoutBuilder(
            builder: (context, bounds) => _body(context, bounds, searching),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, BoxConstraints bounds, bool searching) {
    if (splitLayout(context)) return _landscape(context, bounds, searching);
    final scale = AppTypography.accessibilityScaleOf(context);
    // Keep a usable viewport with the keyboard up or large type. The
    // search field stays in the same scrollable, preserving focus.
    final compact = searching || bounds.maxHeight < 570 || scale > 1.3;
    final deferSummary = searching && selection.count == 0;
    final inline = bounds.maxHeight < 260 || bounds.maxHeight / scale < 170;
    final options = _options(context);
    final summary = _summary(context);
    return FloatingOverlayLayout(
      fadeTop: false,
      overlayPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      bottom: inline || deferSummary
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [if (!compact) options, summary],
            ),
      bodyBuilder: (context, padding) => CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  filters,
                  if (compact) options,
                  if (inline && !deferSummary) summary,
                ],
              ),
            ),
          ),
          if (searching && itemCount == 0)
            const SliverToBoxAdapter(child: SizedBox(height: 4))
          else if (compact)
            SliverToBoxAdapter(child: _selectionActions(context))
          else
            SliverLayoutBuilder(
              builder: (context, geometry) => PinnedHeaderSliver(
                child: _selectionActions(
                  context,
                  pinned: geometry.scrollOffset > 0,
                ),
              ),
            ),
          _results(
            compact,
            inline
                ? 16 + MediaQuery.viewPaddingOf(context).bottom
                : padding.bottom,
          ),
          if (deferSummary)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: summary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _landscape(
    BuildContext context,
    BoxConstraints bounds,
    bool searching,
  ) {
    final width = (bounds.maxWidth * .46).clamp(220.0, 410.0);
    final pin = !searching && bounds.maxHeight >= 190;
    final controls = MediaQuery.withClampedTextScaling(
      maxScaleFactor: (width / 240).clamp(1.0, 1.4),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  filters,
                  _options(context, split: true),
                  if (!pin) _summary(context, split: true),
                ],
              ),
            ),
          ),
          if (pin)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: _summary(context, split: true),
            ),
        ],
      ),
    );
    return SafeArea(
      child: Row(
        children: [
          SizedBox(width: width, child: controls),
          Expanded(
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (!searching)
                  SliverToBoxAdapter(
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.25,
                      child: _selectionActions(context, split: true),
                    ),
                  ),
                _results(true, 8, split: true),
                if (searching && (itemCount > 0 || selection.count > 0))
                  SliverToBoxAdapter(
                    child: _selectionActions(context, split: true),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _results(bool compact, double bottom, {bool split = false}) {
    if (loading || failed || itemCount == 0) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            split ? 4 : 16,
            4,
            split ? 10 : 16,
            bottom,
          ),
          child: loading
              ? const Center(child: HyperProgress())
              : _emptyState(compact),
        ),
      );
    }
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(split ? 4 : 16, 4, split ? 10 : 16, bottom),
      sliver: SliverList.builder(
        itemCount: itemCount,
        itemBuilder: (context, index) {
          const radius = Radius.circular(AppRadii.large);
          return Material(
            color: AppEntityTokens.fillFor(context),
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.vertical(
              top: index == 0 ? radius : Radius.zero,
              bottom: index == itemCount - 1 ? radius : Radius.zero,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (index != 0)
                  const HyperDivider(
                    height: 1,
                    thickness: 0.5,
                    indent: 48,
                    endIndent: 16,
                  ),
                itemBuilder(context, index),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _emptyState(bool compact) {
    if (failed) {
      return EmptyState(
        icon: Icons.error_outline,
        title: '$recordName加载失败',
        isCompact: compact,
        actionIcon: Icons.refresh_rounded,
        actionLabel: '重试',
        onAction: onRetry,
      );
    }
    if (filtered) {
      return EmptyState(
        icon: Icons.search_off,
        title: '没有找到符合条件的$recordName',
        isCompact: compact,
        actionIcon: Icons.filter_alt_off,
        actionLabel: '清除筛选',
        onAction: onReset,
      );
    }
    return EmptyState(
      icon: onToggleTime == null
          ? Icons.receipt_long_outlined
          : Icons.description_outlined,
      title: '暂无$recordName',
      isCompact: compact,
      actionLabel: '添加$recordName',
      actionIcon: Icons.add,
      onAction: onAdd,
    );
  }

  Widget _selectionActions(
    BuildContext context, {
    bool pinned = false,
    bool split = false,
  }) {
    final theme = Theme.of(context);
    final canSelect = !loading && !failed && itemCount > 0;
    final actions = Padding(
      padding: EdgeInsets.symmetric(horizontal: split ? 6 : 16),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HyperAction(
                tone: HyperTone.text,
                onPressed: canSelect ? onSelectAll : null,
                child: const Text('全选'),
              ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: canSelect ? onInvert : null,
                child: const Text('反选'),
              ),
              if (split)
                HyperIconAction(
                  tooltip: '清空选择',
                  onPressed: selection.count == 0 ? null : onClear,
                  icon: const HyperIcon(Icons.clear_rounded, size: 19),
                ),
            ],
          ),
          Text(
            itemCount == selection.total
                ? '共 $itemCount ${selection.unit}'
                : '当前 $itemCount / 共 ${selection.total} ${selection.unit}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ],
      ),
    );
    if (!pinned) return actions;
    return GlassSurface(
      preset: GlassSurfacePreset.floating,
      borderRadius: BorderRadius.zero,
      boxShadow: const [],
      showHighlights: false,
      fillColor: AppGlassTokens.panelFillFor(context),
      child: actions,
    );
  }

  Widget _remark() => ExportRemarkField(
    title: '$material备注',
    value: remark,
    compact: true,
    onChanged: onRemark,
  );

  Widget _options(BuildContext context, {bool split = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (onToggleTime != null)
              MergeSemantics(
                child: HyperPress(
                  onTap: onToggleTime,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HyperCheck(
                        value: showTime,
                        onChanged: (_) => onToggleTime!(),
                      ),
                      const Flexible(child: Text('标注订单时间')),
                    ],
                  ),
                ),
              ),
            if (!split) _remark(),
          ],
        ),
        if (remark != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              remark!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _summary(BuildContext context, {bool split = false}) {
    final theme = Theme.of(context);
    final selected = selection.count > 0;
    final label = '已选 ${selection.count} ${selection.unit}';
    final ready = selected && !exporting && !loading && !failed;
    Widget review(Widget child) => !ready
        ? child
        : Semantics(
            button: true,
            onTap: onReview,
            label: [
              label,
              if (selection.hidden > 0)
                '筛选外 ${selection.hidden} ${selection.unit}',
              '合计 ${DateFormatter.formatAmount(selection.amount)}',
            ].join('，'),
            hint: '查看已选$recordName',
            excludeSemantics: true,
            child: HyperPress(
              onTap: onReview,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: child,
                ),
              ),
            ),
          );
    final count = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: theme.textTheme.bodySmall),
            if (ready)
              HyperIcon(
                Icons.keyboard_arrow_up_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
          ],
        ),
        if (!loading && selection.hidden > 0)
          Text(
            '筛选外 ${selection.hidden} ${selection.unit}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
      ],
    );
    final amount = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '合计 ${DateFormatter.formatAmount(selection.amount)}',
        style: theme.textTheme.titleMedium?.copyWith(
          fontFeatures: AppTypography.tabularFigures,
        ),
      ),
    );
    if (split) {
      return Row(
        children: [
          Expanded(
            flex: 6,
            child: review(
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height < 350 ? 48 : 80,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [count, amount],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 5,
            child: HyperAction(
              semanticLabel: '导出$material',
              padding: const EdgeInsets.symmetric(horizontal: 9),
              onPressed: ready ? onExport : null,
              child: exporting
                  ? const HyperProgress()
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('导出$material'),
                    ),
            ),
          ),
        ],
      );
    }
    final clear = HyperIconAction(
      tooltip: '清空选择',
      onPressed: onClear,
      icon: const HyperIcon(Icons.close_rounded, size: 19),
    );
    final export = AppButton(
      text: '导出$material',
      isFullWidth: true,
      isDense: true,
      height: 48,
      onPressed: ready ? onExport : null,
      isLoading: exporting,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final scale = AppTypography.accessibilityScaleOf(context);
        if (bounds.maxWidth / scale < 290) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: review(
                      Row(
                        children: [
                          Flexible(
                            flex: 2,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: count,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 3,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: amount,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (selected) clear,
                ],
              ),
              const SizedBox(height: 6),
              export,
            ],
          );
        }
        return Row(
          children: [
            Expanded(
              child: review(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [count, const SizedBox(height: 2), amount],
                ),
              ),
            ),
            if (selected) clear,
            const SizedBox(width: 6),
            Expanded(child: export),
          ],
        );
      },
    );
  }
}

class QuickExportFilters<T extends Enum> extends StatelessWidget {
  const QuickExportFilters({
    super.key,
    required this.searchController,
    required this.hint,
    required this.onSearch,
    required this.choices,
    required this.filter,
    required this.onFilter,
    required this.pickDates,
    required this.clearDates,
    this.start,
    this.end,
  });

  final TextEditingController searchController;
  final String hint;
  final ValueChanged<String> onSearch;
  final Map<T, String> choices;
  final T filter;
  final ValueChanged<T> onFilter;
  final VoidCallback pickDates, clearDates;
  final DateTime? start, end;

  Widget get calendar => HyperIconAction(
    onPressed: pickDates,
    icon: const HyperIcon(Icons.date_range_rounded),
    tooltip: '日期筛选',
  );

  @override
  Widget build(BuildContext context) {
    final startLabel = start == null ? '' : DateFormatter.formatDisplay(start!);
    final endLabel = end == null ? '' : DateFormatter.formatDisplay(end!);
    final dates = startLabel == endLabel
        ? startLabel
        : '$startLabel — $endLabel';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: AppTextField(
                controller: searchController,
                hint: hint,

                prefixIcon: const HyperIcon(Icons.search_rounded),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : HyperIconAction(
                        tooltip: '清除搜索',
                        icon: const HyperIcon(Icons.cancel_rounded, size: 20),
                        onPressed: () {
                          searchController.clear();
                          onSearch('');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                onChanged: onSearch,
                textInputAction: TextInputAction.search,
                onSubmitted: onSearch,
              ),
            ),
            if (!QuickExportView.splitLayout(context)) ...[
              const SizedBox(width: 8),
              calendar,
            ],
          ],
        ),
        SizedBox(height: QuickExportView.splitLayout(context) ? 4 : 10),
        HyperSegments<T>(
          options: choices,
          selected: filter,
          onChanged: onFilter,
        ),
        if (start != null || end != null) ...[
          const SizedBox(height: 6),
          HyperDateTag(
            label: Text(dates),
            onDeleted: clearDates,
            deleteButtonTooltipMessage: '清除日期筛选',
          ),
        ],
      ],
    );
  }
}
