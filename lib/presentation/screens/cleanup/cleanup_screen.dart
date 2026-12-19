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
import 'package:receipt_tamer/presentation/widgets/common/relation_candidate.dart';

class CleanupScreen extends ConsumerStatefulWidget {
  const CleanupScreen({super.key, required this.mode});
  final CleanupMode mode;

  @override
  ConsumerState<CleanupScreen> createState() => _CleanupScreenState();
}

class _CleanupScreenState extends ConsumerState<CleanupScreen> {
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
    if (result != null && mounted) {
      await _actions.setDateRange(result.startDate, result.endDate);
    }
  }

  Future<void> _change(Future<String?> Function() update) async {
    if (_changing || _checking) return;
    setState(() => _changing = true);
    try {
      final message = await update();
      if (message != null && mounted) {
        AppNotice.show(
          context,
          message,
          tone: AppNoticeTone.linkage,
          duration: const Duration(seconds: 2),
        );
      }
    } finally {
      if (mounted) setState(() => _changing = false);
    }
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
      final int relatedCount;
      try {
        relatedCount = _orders
            ? await _actions.getRelatedInvoiceCount()
            : await _actions.getRelatedOrderCount();
      } catch (error, trace) {
        logService.e(LogConfig.moduleUi, '核对清理范围失败', error, trace);
        if (mounted) AppNotice.error(context, '无法核对关联记录，请重试');
        return;
      }
      if (!mounted || !identical(state, ref.read(cleanupProvider))) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => GlassAlertDialog(
          title: const Text('确认删除'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确定要删除 ${state.totalSelectedCount} $_unit$_noun吗？'),
              if (state.cascadeIds.isNotEmpty)
                Text(
                  '直接选择 ${state.visibleSelectedIds.length} $_unit，关联带入 ${state.cascadeIds.length} $_unit。',
                ),
              if (state.hiddenCascadeCount > 0)
                Text(
                  '其中 ${state.hiddenCascadeCount} $_unit$_noun在筛选范围外。',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Text(
                '删除$_noun金额合计：${DateFormatter.formatAmount(state.selectedTotalAmount)}',
              ),
              if (state.deleteRelatedItems && relatedCount > 0)
                Text('将同时删除 $relatedCount ${_orders ? '张' : '条'}关联$_other。'),
              const SizedBox(height: 12),
              const Text('此操作不可撤销。'),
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
        if (current.errorMessage != null) {
          AppNotice.error(context, '删除失败：${current.errorMessage}');
        }
        return;
      }
      final shouldLeave =
          _available(current) == 0 && current.refreshWarningMessage == null;
      await _showResultDialog(result);
      if (mounted && shouldLeave) context.pop();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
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
                Text('释放空间: ${_formatBytes(result.spaceFreedBytes)}'),
              if (result.filesFailedToDelete > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '${result.filesFailedToDelete} 个附件未能删除，'
                  '数据已安全清理，可稍后清理孤儿文件。',
                ),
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
    final state = ref.watch(cleanupProvider);
    final busy = state.isLoading || state.isDeleting || _changing || _checking;
    final hasItems = _available(state) > 0;
    final hidden = state.cascadeIds.difference(state.visibleIds);
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final summary = _buildSummary(state);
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
              final inline =
                  bounds.maxHeight < 380 ||
                  scale > 1.4 ||
                  bounds.maxWidth < 334;
              return FloatingOverlayLayout(
                bottom: inline ? null : summary,
                bodyBuilder: (context, padding) => CustomScrollView(
                  slivers: [
                    _buildControls(
                      state,
                      busy: busy,
                      summary: inline ? summary : null,
                    ),
                    if (state.isLoading)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: HyperProgress()),
                        ),
                      )
                    else if (!hasItems)
                      SliverToBoxAdapter(
                        child: EmptyState(
                          icon: Icons.inbox_outlined,
                          title: '暂无$_noun数据',
                        ),
                      )
                    else ...[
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
                        height: inline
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

  Widget _buildControls(
    CleanupState state, {
    required bool busy,
    required Widget? summary,
  }) {
    final hasItems = _available(state) > 0;
    final total = state.totalSelectedCount;
    final colors = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
                    : (_) => _change(() async {
                        await _actions.toggleDeleteRelatedItems();
                        return null;
                      }),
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
                      : () => _change(_actions.selectAll),
                  icon: const HyperIcon(Icons.select_all, size: 18),
                  child: const Text('全选'),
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
                    '${DateFormatter.formatDisplay(state.startDate!)} - ${DateFormatter.formatDisplay(state.endDate!)}',
                  ),
                  onDeleted: busy ? null : _actions.clearDateRange,
                ),
              ),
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
                  Text(
                    '直接选择 ${state.visibleSelectedIds.length} $_unit',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (total > 0 && state.deleteRelatedItems)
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
              _notice(
                '操作失败：$message',
                '重试',
                busy ? null : _actions.loadAvailableItems,
              ),
            if (state.refreshWarningMessage case final message?)
              _notice(
                message,
                '重试刷新',
                busy ? null : _actions.retryRefreshAfterCleanup,
              ),
            if (summary != null)
              AppCard(margin: EdgeInsets.zero, child: summary),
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
    final rawDate = order?.orderDate ?? invoice?.invoiceDate;
    final date = rawDate == null ? null : DateTime.tryParse(rawDate);
    final formatted = date == null
        ? rawDate ?? '-'
        : DateFormatter.formatDisplay(date);
    final mealTime = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(order?.mealTime),
    );
    final name = order?.shopName ?? invoice?.sellerName ?? '';
    final count =
        (_orders ? state.orderInvoiceCount[id] : state.invoiceOrderCount[id]) ??
        0;
    final status = [
      if (cascade) '关联带入',
      if (count > 0) _orders ? '已关联 $count 张发票' : '关联 $count 条订单',
    ].join(' · ');
    void toggle() => _change(() => _actions.toggleSelection(id));
    if (order == null && invoice == null) return Text('$_noun #$id');
    return RelationCandidate(
      showChevron: false,
      selected: selected,
      selectionColor: cascade ? colors.tertiary : null,
      title: name.isNotEmpty
          ? name
          : _orders
          ? '未命名店铺'
          : '未填写销售方',
      date: _orders ? '$formatted $mealTime' : formatted,
      number: order?.orderNumber ?? invoice!.invoiceNumber,
      amount: order?.amount ?? invoice!.totalAmount,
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

  Widget _buildSummary(CleanupState state) {
    final colors = Theme.of(context).colorScheme;
    final hidden = state.hiddenCascadeCount;
    final totals = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '将删除 ${state.totalSelectedCount} $_unit$_noun',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (hidden > 0)
          Text('含范围外 $hidden $_unit', style: TextStyle(color: colors.error)),
        Text(
          '合计: ${DateFormatter.formatAmount(state.selectedTotalAmount)}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    );
    final action = HyperAction(
      backgroundColor: colors.error,
      onPressed: _canDelete(state) ? _confirmDelete : null,
      icon: state.isDeleting
          ? const SizedBox.square(
              dimension: 16,
              child: HyperProgress(strokeWidth: 2, color: Colors.white),
            )
          : const HyperIcon(Icons.delete_outline),
      child: Text(state.isDeleting ? '删除中...' : '确认删除'),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth <
            MediaQuery.textScalerOf(context).scale(16) * 16 + 40) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [totals, const SizedBox(height: 8), action],
          );
        }
        return Row(
          children: [
            Expanded(child: totals),
            const SizedBox(width: 8),
            action,
          ],
        );
      },
    );
  }
}
