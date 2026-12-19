import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/cleanup_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/providers/cleanup_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';

import 'cleanup_review.dart';

class CleanupScreen extends ConsumerStatefulWidget {
  const CleanupScreen({super.key, required this.mode});
  final CleanupMode mode;

  @override
  ConsumerState<CleanupScreen> createState() => _CleanupScreenState();
}

class _CleanupScreenState extends ConsumerState<CleanupScreen> {
  bool _initialized = false;
  bool _checking = false;
  bool _changing = false;

  bool get _orders => widget.mode == CleanupMode.orders;
  String get _noun => _orders ? '订单' : '发票';
  String get _unit => _orders ? '条' : '张';
  String get _other => _orders ? '发票' : '订单';

  int _available(CleanupState state) =>
      _orders ? state.availableOrders.length : state.availableInvoices.length;
  CleanupNotifier get _actions => ref.read(cleanupProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initialized = true;
      _actions.setMode(widget.mode);
      _actions.loadAvailableItems();
    });
  }

  Future<void> _showDateRangePicker() async {
    final state = ref.read(cleanupProvider);
    final result = await LedgerRangePicker.dates(
      context,
      initialStartDate: state.startDate,
      initialEndDate: state.endDate,
    );
    if (result == null || !mounted) return;
    await _applyDates(result.startDate, result.endDate);
  }

  Future<void> _applyDates(DateTime? start, DateTime? end) async {
    final state = ref.read(cleanupProvider);
    if (state.startDate == start && state.endDate == end) return;
    if (state.totalSelectedCount > 0) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => GlassAlertDialog(
          title: Text(start == null ? '清除日期筛选？' : '更换日期？'),
          content: Text(
            '将取消勾选 ${state.totalSelectedCount} $_unit$_noun，单据仍会保留。',
          ),
          actions: [
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            HyperAction(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('继续'),
            ),
          ],
        ),
      );
      if (!mounted ||
          proceed != true ||
          !identical(state, ref.read(cleanupProvider))) {
        return;
      }
    }
    await _actions.setDateRange(start, end);
  }

  Future<void> _change(Future<void> Function() update) async {
    if (_changing || _checking) return;
    setState(() => _changing = true);
    try {
      await update();
      if (mounted && ref.read(cleanupProvider).errorMessage != null) {
        _showError();
      }
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showError() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  bool _canDelete(CleanupState state) =>
      state.mode == widget.mode &&
      !state.isLoading &&
      !state.isDeleting &&
      !_checking &&
      !_changing &&
      state.errorMessage == null &&
      state.visibleSelectedIds.isNotEmpty;

  Future<void> _confirmDelete() async {
    final state = ref.read(cleanupProvider);
    if (!_canDelete(state)) return;
    setState(() => _checking = true);
    try {
      AppNotice.dismissPassive();
      final RelatedRecords linked;
      try {
        linked = await _actions.reviewRelated();
      } on LedgerChanged {
        if (!mounted) return;
        _showError();
        AppNotice.warning(context, '账本已变化，请重新选择');
        await _actions.loadAvailableItems();
        return;
      } catch (error, trace) {
        logService.e(LogConfig.moduleUi, '核对清理范围失败', error, trace);
        if (mounted) AppNotice.error(context, '无法核对关联记录，请重试');
        return;
      }
      if (!mounted || !identical(state, ref.read(cleanupProvider))) return;
      final relatedCount = linked.invoices.length + linked.orders.length;
      final relatedAmount =
          linked.invoices.fold<double>(0, (sum, i) => sum + i.totalAmount) +
          linked.orders.fold<double>(0, (sum, o) => sum + o.amount);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => GlassAlertDialog(
          title: const Text('确认删除'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _amountLine(
                '${state.totalSelectedCount} $_unit$_noun',
                state.selectedTotalAmount,
              ),
              if (state.cascadeIds.isNotEmpty)
                Text(
                  '直接选择 ${state.visibleSelectedIds.length} $_unit，关联带入 ${state.cascadeIds.length} $_unit。',
                ),
              if (state.hiddenCascadeCount > 0)
                Text(
                  '其中 ${state.hiddenCascadeCount} $_unit$_noun在筛选范围外。',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (relatedCount > 0) ...[
                const SizedBox(height: 10),
                if (state.deleteRelatedItems)
                  _amountLine(
                    '同时删除 $relatedCount ${_orders ? '张' : '条'}$_other',
                    relatedAmount,
                    warning: true,
                  )
                else
                  Text(
                    '保留 $relatedCount ${_orders ? '张' : '条'}关联$_other，仅解除关联。',
                  ),
              ],
              HyperAction(
                tone: HyperTone.text,
                padding: EdgeInsets.zero,
                icon: const HyperIcon(Icons.list_alt_rounded),
                onPressed: () => showCleanupReview(context, state, linked),
                child: const Text('核对明细'),
              ),
              const Text('删除后无法恢复。'),
            ],
          ),
          actions: [
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            HyperAction(
              backgroundColor: Theme.of(context).colorScheme.error,
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          !identical(state, ref.read(cleanupProvider))) {
        return;
      }
      final result = await _actions.executeCleanup();
      if (!mounted) return;
      final current = ref.read(cleanupProvider);
      if (result == null) {
        _showError();
        return;
      }
      final shouldLeave =
          _available(current) == 0 &&
          current.startDate == null &&
          current.refreshWarningMessage == null;
      await _showResultDialog(result);
      if (mounted && shouldLeave) context.pop();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Widget _amountLine(String label, double amount, {bool warning = false}) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleMedium?.copyWith(
      color: warning ? theme.colorScheme.error : theme.colorScheme.onSurface,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text(label, style: style),
            Text(DateFormatter.formatAmount(amount), style: style),
          ],
        ),
      ),
    );
  }

  Future<void> _showResultDialog(CleanupResult result) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: GlassAlertDialog(
          title: const Text('清理完成'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_orders || result.ordersDeleted > 0)
                Text('已删除 ${result.ordersDeleted} 条订单'),
              if (!_orders || result.invoicesDeleted > 0)
                Text('已删除 ${result.invoicesDeleted} 张发票'),
              Text('已删除 ${result.filesDeleted} 个文件'),
              if (result.spaceFreedBytes > 0)
                Text('释放空间 ${_formatBytes(result.spaceFreedBytes)}'),
              if (result.filesFailedToDelete > 0) ...[
                const SizedBox(height: 8),
                Text('${result.filesFailedToDelete} 个附件未能删除，单据记录已清理。'),
              ],
            ],
          ),
          actions: [
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(context),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Future<void> _showRule() => showDialog<void>(
    context: context,
    builder: (context) => GlassAlertDialog(
      title: Text('同时删除关联$_other'),
      content: Text(
        _orders ? '关联同一发票的订单会自动选中，包括筛选范围外的订单。' : '关联同一订单的发票会自动选中，包括筛选范围外的发票。',
      ),
      actions: [
        HyperAction(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(cleanupProvider);
    final state = _initialized && data.mode == widget.mode
        ? data
        : CleanupState(mode: widget.mode, isLoading: true);
    final busy = state.isLoading || state.isDeleting || _changing || _checking;
    final hasItems = _available(state) > 0;
    final hidden = state.cascadeIds.difference(state.visibleIds);
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final hasSelection =
        state.totalSelectedCount > 0 && state.errorMessage == null;
    return PopScope(
      canPop: !state.isDeleting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && state.isDeleting) {
          AppNotice.warning(context, '正在删除数据，完成后即可返回');
        }
      },
      child: GlassPageScaffold(
        tint: const Color(0xFFFFB499),
        light: const Color(0xFFFFE1B0),
        appBar: HyperBar(
          title: Text('选择要删除的$_noun'),
          actions: [
            HyperIconAction(
              icon: const HyperIcon(Icons.info_outline),
              tooltip: '关联删除规则',
              onPressed: _showRule,
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final compact =
                  bounds.maxHeight < 380 ||
                  scale > 1.4 ||
                  bounds.maxWidth < 334;
              return FloatingOverlayLayout(
                bottomMargin: EdgeInsets.fromLTRB(12, 0, 12, compact ? 6 : 12),
                overlayPadding: EdgeInsets.all(compact ? 6 : 12),
                bottom: hasSelection
                    ? _buildSummary(state, compact: compact)
                    : null,
                bodyBuilder: (context, padding) => CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    _buildControls(state, busy: busy),
                    if (state.isLoading)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: HyperProgress()),
                        ),
                      )
                    else if (!hasItems &&
                        state.errorMessage == null &&
                        state.refreshWarningMessage == null)
                      SliverToBoxAdapter(
                        child: EmptyState(
                          icon: _orders
                              ? Icons.receipt_long_rounded
                              : Icons.article_rounded,
                          title: state.startDate != null
                              ? '所选日期内没有$_noun'
                              : '暂无$_noun数据',
                          actionLabel: state.startDate != null
                              ? '清除日期筛选'
                              : null,
                          onAction: state.startDate != null && !busy
                              ? () => _applyDates(null, null)
                              : null,
                        ),
                      )
                    else if (hasItems) ...[
                      if (hidden.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(22, 10, 22, 8),
                            child: Text(
                              '筛选范围外 · ${hidden.length} $_unit',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(color: colors.error),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverList.list(
                            children: [
                              for (final id in hidden)
                                _buildCandidate(
                                  state,
                                  id,
                                  hidden: true,
                                  enabled: false,
                                ),
                            ],
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(22, 10, 22, 8),
                            child: Text(
                              '当前范围',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ),
                      ],
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.builder(
                          itemCount: _available(state),
                          itemBuilder: (_, index) {
                            final id = _orders
                                ? state.availableOrders[index].id
                                : state.availableInvoices[index].id;
                            if (id == null) return const SizedBox.shrink();
                            return _buildCandidate(
                              state,
                              id,
                              index: index,
                              enabled: !busy,
                            );
                          },
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: !hasSelection
                            ? MediaQuery.paddingOf(context).bottom + 16
                            : padding.bottom,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildControls(CleanupState state, {required bool busy}) {
    final hasItems = _available(state) > 0;
    final total = state.totalSelectedCount;
    final all = hasItems && state.visibleIds.every(state.isSelected);
    final colors = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppCard(
              padding: EdgeInsets.zero,
              margin: EdgeInsets.zero,
              child: HyperToggleRow(
                title: Text('同时删除关联$_other'),
                value: state.deleteRelatedItems,
                onChanged: busy
                    ? null
                    : (_) => _change(_actions.toggleDeleteRelatedItems),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                HyperAction(
                  tone: HyperTone.text,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: busy || !hasItems
                      ? null
                      : () => _change(
                          all ? _actions.invertSelection : _actions.selectAll,
                        ),
                  icon: const HyperIcon(Icons.select_all, size: 18),
                  child: Text(all ? '取消全选' : '全选'),
                ),
                HyperAction(
                  tone: HyperTone.text,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: busy || !hasItems
                      ? null
                      : () => _change(_actions.invertSelection),
                  icon: const HyperIcon(Icons.flip, size: 18),
                  child: const Text('反选'),
                ),
                HyperAction(
                  tone: HyperTone.text,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: busy ? null : _showDateRangePicker,
                  icon: const HyperIcon(Icons.calendar_month, size: 18),
                  child: Text(state.startDate != null ? '修改日期' : '日期筛选'),
                ),
              ],
            ),
            if (state.startDate != null && state.endDate != null)
              Align(
                alignment: Alignment.centerLeft,
                child: HyperDateTag(
                  label: Text(
                    DateUtils.isSameDay(state.startDate, state.endDate)
                        ? DateFormatter.formatDisplay(state.startDate!)
                        : '${DateFormatter.formatDisplay(state.startDate!)} 至 ${DateFormatter.formatDisplay(state.endDate!)}',
                  ),
                  onDeleted: busy ? null : () => _applyDates(null, null),
                ),
              ),
            if (hasItems)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text(
                      '当前范围 ${_available(state)} $_unit',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (total > 0)
                      Text(
                        '直接选择 ${state.visibleSelectedIds.length} $_unit',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (state.cascadeIds.isNotEmpty)
                      Text(
                        '关联带入 ${state.cascadeIds.length} $_unit',
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: colors.tertiary),
                      ),
                  ],
                ),
              ),
            if (state.errorMessage case final message?)
              _notice(message, '重试', busy ? null : _actions.loadAvailableItems),
            if (state.refreshWarningMessage case final message?)
              _notice(
                message,
                '重试刷新',
                busy ? null : _actions.retryRefreshAfterCleanup,
              ),
          ],
        ),
      ),
    );
  }

  Widget _notice(String text, String action, VoidCallback? retry) {
    final colors = Theme.of(context).colorScheme;
    return AppCard(
      backgroundColor: colors.errorContainer,
      margin: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(text, style: TextStyle(color: colors.onErrorContainer)),
          HyperAction(
            tone: HyperTone.text,
            onPressed: retry,
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Widget _buildCandidate(
    CleanupState state,
    int id, {
    int? index,
    bool hidden = false,
    required bool enabled,
  }) {
    final colors = Theme.of(context).colorScheme;
    final cascade = state.isCascadeSelected(id);
    final selected = state.isSelected(id);
    final order = !_orders
        ? null
        : hidden
        ? state.cascadeOrders[id]
        : state.availableOrders[index!];
    final invoice = _orders
        ? null
        : hidden
        ? state.cascadeInvoices[id]
        : state.availableInvoices[index!];
    final count =
        (_orders ? state.orderInvoiceCount[id] : state.invoiceOrderCount[id]) ??
        0;
    final status = [
      if (cascade) '关联带入',
      if (count > 0) _orders ? '已关联 $count 张发票' : '关联 $count 条订单',
    ].join(' · ');
    void toggle() => _change(() => _actions.toggleSelection(id));
    if (order == null && invoice == null) return Text('$_noun #$id');
    return CleanupReceipt(
      order: order,
      invoice: invoice,
      selected: selected,
      selectionColor: cascade ? colors.tertiary : null,
      status: status.isEmpty
          ? null
          : Text(
              status,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cascade ? colors.tertiary : colors.primary,
              ),
            ),
      onTap: enabled ? toggle : null,
      leading: cascade
          ? HyperIcon(Icons.link, color: colors.tertiary)
          : HyperCheck(
              value: selected,
              onChanged: enabled ? (_) => toggle() : null,
            ),
    );
  }

  Widget _buildSummary(CleanupState state, {required bool compact}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hidden = state.hiddenCascadeCount;
    final count = state.totalSelectedCount;
    final amount = DateFormatter.formatAmount(state.selectedTotalAmount);
    final labels = [
      Text(
        compact ? '$count $_unit$_noun' : '将删除 $count $_unit$_noun',
        style: theme.textTheme.titleSmall,
      ),
      if (hidden > 0)
        Text(
          '含范围外 $hidden $_unit',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
        ),
      Text(amount, style: theme.textTheme.bodyMedium),
    ];
    final totals = Semantics(
      liveRegion: true,
      child: compact
          ? Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: labels,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: labels,
            ),
    );
    final action = HyperAction(
      backgroundColor: colors.error,
      onPressed: _canDelete(state) ? _confirmDelete : null,
      icon: state.isDeleting
          ? const SizedBox.square(
              dimension: 16,
              child: HyperProgress(strokeWidth: 2, color: Colors.white),
            )
          : compact
          ? null
          : const HyperIcon(Icons.delete_outline),
      child: Text(state.isDeleting ? '删除中…' : '确认删除'),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final unit = MediaQuery.textScalerOf(context).scale(16);
        if (bounds.maxWidth < unit * 10 + 56) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                liveRegion: true,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  children: [
                    Text('$count $_unit', style: theme.textTheme.bodySmall),
                    if (hidden > 0)
                      Text(
                        '范围外 $hidden $_unit',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    Text(amount, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              action,
            ],
          );
        }
        return Row(
          children: [
            const SizedBox(width: 6),
            Expanded(child: totals),
            const SizedBox(width: 8),
            action,
          ],
        );
      },
    );
  }
}
