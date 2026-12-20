import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/uninvoiced_shop_summary.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/providers/invoice_assistant_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_selection_row.dart';

class InvoiceAssistantScreen extends ConsumerStatefulWidget {
  const InvoiceAssistantScreen({super.key, this.initialRange});
  final LedgerDateRange? initialRange;

  @override
  ConsumerState<InvoiceAssistantScreen> createState() =>
      _InvoiceAssistantScreenState();
}

class _InvoiceAssistantScreenState
    extends ConsumerState<InvoiceAssistantScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      if (!mounted) return;
      final range = widget.initialRange;
      final actions = ref.read(invoiceAssistantProvider.notifier);
      if (range == null) {
        await actions.clearDateRange();
      } else {
        await actions.setDateRange(range.startDate, range.endDate);
      }
    });
  }

  Future<void> _showDateRangePicker() async {
    final state = ref.read(invoiceAssistantProvider);
    final result = await LedgerRangePicker.dates(
      context,
      initialStartDate: state.startDate,
      initialEndDate: state.endDate,
    );

    if (result != null && mounted) {
      await ref
          .read(invoiceAssistantProvider.notifier)
          .setDateRange(result.startDate, result.endDate);
    }
  }

  Future<void> _openInvoiceEditor() async {
    final state = ref.read(invoiceAssistantProvider);
    if (state.selectedOrderIds.isEmpty) {
      AppNotice.warning(context, '请选择订单', duration: const Duration(seconds: 4));
      return;
    }

    final uri = Uri(
      path: '/invoices/new',
      queryParameters: {'orderIds': state.selectedOrderIds.join(',')},
    );
    final revision = LedgerCoordinator.revision;
    final saved = await context.push<bool>(uri.toString());

    if (mounted && (saved == true || LedgerCoordinator.revision != revision)) {
      await ref.read(invoiceAssistantProvider.notifier).loadSummaries();
    }
  }

  Future<void> _openOrder(Order order) async {
    final id = order.id;
    if (id == null || id <= 0) return;
    final revision = LedgerCoordinator.revision;
    await context.push('/orders/$id');
    if (mounted && LedgerCoordinator.revision != revision) {
      await ref.read(invoiceAssistantProvider.notifier).loadSummaries();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(invoiceAssistantProvider);
    final actions = ref.read(invoiceAssistantProvider.notifier);
    final shops = state.summaries;
    final filtered = state.startDate != null;
    final failed = state.errorMessage != null;
    final count = shops.fold<int>(0, (n, shop) => n + shop.orderCount);
    final amount = shops.fold<double>(0, (n, shop) => n + shop.totalAmount);

    final short = MediaQuery.sizeOf(context).height < 440;
    final showBar = shops.isNotEmpty && (!short || state.hasSelection);
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('待关联发票订单'),
        actions: [
          HyperIconAction(
            onPressed: state.isLoadingSummaries ? null : _showDateRangePicker,
            icon: const HyperIcon(Icons.date_range),
            tooltip: '日期筛选',
          ),
        ],
      ),
      body: FloatingOverlayLayout(
        fadeTop: false,
        overlayPadding: short
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
            : const EdgeInsets.all(12),
        bottom: showBar ? _buildBottomBar(context, state, short) : null,
        bodyBuilder: (context, padding) => HyperRefresh(
          onRefresh: actions.loadSummaries,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (filtered) ...[
                        HyperDateTag(
                          label: Text(_dates(state.startDate!, state.endDate)),
                          onDeleted: actions.clearDateRange,
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (!failed && !state.isLoadingSummaries)
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Text(
                                '${shops.length} 家店铺 · $count 笔订单',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              Text(
                                DateFormatter.formatAmount(amount),
                                style: AppTypography.amount(
                                  context,
                                  fontSize: 17,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (failed && shops.isNotEmpty)
                        HyperAction(
                          tone: HyperTone.text,
                          onPressed: actions.loadSummaries,
                          icon: const HyperIcon(Icons.refresh),
                          child: const Text('加载失败，重试'),
                        ),
                    ],
                  ),
                ),
              ),
              if (state.isLoadingSummaries || shops.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: state.isLoadingSummaries
                      ? const Center(child: HyperProgress())
                      : EmptyState(
                          icon: failed
                              ? Icons.error_outline
                              : Icons.receipt_long,
                          title: failed ? '订单加载失败' : '暂无待关联发票订单',
                          actionIcon: failed
                              ? Icons.refresh
                              : Icons.calendar_month,
                          actionLabel: failed
                              ? '重试'
                              : filtered
                              ? '查看全部日期'
                              : null,
                          onAction: failed
                              ? actions.loadSummaries
                              : filtered
                              ? actions.clearDateRange
                              : null,
                        ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    showBar
                        ? padding.bottom
                        : MediaQuery.paddingOf(context).bottom + 12,
                  ),
                  sliver: SliverList.builder(
                    itemCount: shops.length,
                    itemBuilder: (context, index) {
                      final summary = shops[index];
                      final key = summary.shopKey;
                      return _ShopSummaryCard(
                        summary: summary,
                        isExpanded: state.expandedShopKey == key,
                        isLoading: state.loadingShopKeys.contains(key),
                        orders: state.ordersByShop[key] ?? const [],
                        selectedOrderIds: state.selectedShopKey == key
                            ? state.selectedOrderIds
                            : const {},
                        onTap: () => actions.loadOrdersForShop(key),
                        onSelectAll: () => _select(
                          summary,
                          () => actions.selectAllForShop(key),
                        ),
                        onClearSelection: actions.clearSelection,
                        onToggleOrder: (order) => _select(
                          summary,
                          () => actions.toggleOrderSelection(
                            shopKey: key,
                            order: order,
                          ),
                        ),
                        onOpenOrder: _openOrder,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _dates(DateTime start, DateTime? end) {
    final first = DateFormatter.formatDisplay(start);
    if (end == null || end == start) return first;
    return '$first — ${DateFormatter.formatDisplay(end)}';
  }

  Future<void> _select(
    UninvoicedShopSummary target,
    VoidCallback select,
  ) async {
    final before = ref.read(invoiceAssistantProvider);
    if (before.hasSelection && before.selectedShopKey != target.shopKey) {
      final change = await showDialog<bool>(
        context: context,
        builder: (dialog) => GlassAlertDialog(
          title: const Text('切换店铺？'),
          content: Text(
            '将清空已选的 ${before.selectedOrderIds.length} 笔订单，改选“${target.displayName}”的订单。',
          ),
          actions: [
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('保留原选择'),
            ),
            HyperAction(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('切换店铺'),
            ),
          ],
        ),
      );
      if (change != true ||
          !mounted ||
          ref.read(invoiceAssistantProvider) != before) {
        return;
      }
    }
    select();
  }

  Future<void> _reviewSelection(
    InvoiceAssistantState state,
    String shop,
  ) async {
    final orders =
        (state.ordersByShop[state.selectedShopKey] ?? const <Order>[])
            .where((order) => state.selectedOrderIds.contains(order.id))
            .toList();
    final order = await showGlassContentBottomSheet<Order>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) {
        final theme = Theme.of(sheet);
        return ListView.builder(
          shrinkWrap: true,
          itemCount: orders.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(shop, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 10,
                      children: [
                        Text(
                          '已选 ${orders.length} 笔',
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          '合计 ${DateFormatter.formatAmount(state.selectedTotalAmount)}',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }
            final item = orders[i - 1];
            return Column(
              children: [
                const HyperDivider(height: 1),
                HyperPreference(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  onTap: () => Navigator.pop(sheet, item),
                  title: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(_dateAndMeal(sheet, item)),
                        Text(
                          DateFormatter.formatAmount(item.amount),
                          style: AppTypography.amount(sheet, fontSize: 16),
                        ),
                      ],
                    ),
                  ),
                  detail: item.orderNumber.isEmpty
                      ? null
                      : Text(item.orderNumber),
                  trailing: const HyperIcon(Icons.chevron_right),
                ),
              ],
            );
          },
        );
      },
    );
    if (order != null && mounted) await _openOrder(order);
  }

  Widget _buildBottomBar(
    BuildContext context,
    InvoiceAssistantState state,
    bool short,
  ) {
    final theme = Theme.of(context);
    final amount = DateFormatter.formatAmount(state.selectedTotalAmount);
    final selected = state.summaries
        .where((s) => s.shopKey == state.selectedShopKey)
        .firstOrNull;
    final count = '已选 ${state.selectedOrderIds.length} 笔';
    final narrow =
        !short &&
        MediaQuery.sizeOf(context).width <
            165 + MediaQuery.textScalerOf(context).scale(16) * 12;
    final compact = short || narrow;
    final countText = Text(count, style: theme.textTheme.bodySmall);
    final total = Text('合计 $amount', style: theme.textTheme.titleMedium);
    final review = selected == null
        ? null
        : () => _reviewSelection(state, selected.displayName);
    final summary = Semantics(
      container: true,
      button: review != null,
      onTap: review,
      excludeSemantics: true,
      label: [
        if (selected != null) selected.displayName,
        count,
        '合计 $amount',
      ].join('，'),
      hint: review == null ? null : '查看已选订单',
      child: HyperPress(
        onTap: review,
        borderRadius: BorderRadius.circular(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: compact
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            children: [
                              countText,
                              const SizedBox(width: 12),
                              total,
                            ],
                          ),
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (selected != null &&
                              state.expandedShopKey != state.selectedShopKey)
                            Text(
                              selected.displayName,
                              style: theme.textTheme.bodySmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          countText,
                          const SizedBox(height: 2),
                          FittedBox(fit: BoxFit.scaleDown, child: total),
                        ],
                      ),
              ),
              if (review != null) ...[
                const SizedBox(width: 6),
                HyperIcon(
                  Icons.expand_less,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    final submit = AppButton(
      text: '关联发票',
      isDense: true,
      isFullWidth: !short,
      onPressed: state.hasSelection ? _openInvoiceEditor : null,
    );
    final row = Row(
      children: [
        Expanded(child: summary),
        if (state.hasSelection)
          HyperIconAction(
            tooltip: '清空选择',
            icon: const HyperIcon(Icons.close_rounded, size: 19),
            onPressed: ref
                .read(invoiceAssistantProvider.notifier)
                .clearSelection,
          ),
        if (!narrow) ...[
          const SizedBox(width: 6),
          if (short) submit else Flexible(child: submit),
        ],
      ],
    );
    if (!narrow) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [row, const SizedBox(height: 4), submit],
    );
  }
}

class _ShopSummaryCard extends StatelessWidget {
  final UninvoicedShopSummary summary;
  final bool isExpanded;
  final bool isLoading;
  final List<Order> orders;
  final Set<int> selectedOrderIds;
  final VoidCallback onTap;
  final VoidCallback onSelectAll;
  final VoidCallback onClearSelection;
  final ValueChanged<Order> onToggleOrder;
  final ValueChanged<Order> onOpenOrder;

  const _ShopSummaryCard({
    required this.summary,
    required this.isExpanded,
    required this.isLoading,
    required this.orders,
    required this.selectedOrderIds,
    required this.onTap,
    required this.onSelectAll,
    required this.onClearSelection,
    required this.onToggleOrder,
    required this.onOpenOrder,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        shape: const MiuixSquircleBorder(cornerRadius: AppRadii.card),
        color: AppEntityTokens.fillFor(context),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Semantics(
              expanded: isExpanded,
              button: true,
              child: HyperPress(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 15,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              summary.displayName,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${summary.orderCount} 笔',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  DateFormatter.formatAmount(
                                    summary.totalAmount,
                                  ),
                                  style: AppTypography.amount(
                                    context,
                                    fontSize: 16,
                                  ),
                                ),
                                if (selectedOrderIds.isNotEmpty)
                                  Text(
                                    '已选 ${selectedOrderIds.length} 笔',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      HyperIcon(
                        isExpanded ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (isExpanded) ...[
              const HyperDivider(height: 1, indent: 16, endIndent: 16),
              if (isLoading)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: HyperProgress()),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      children: [
                        HyperAction(
                          tone: HyperTone.text,
                          onPressed: orders.isEmpty ? null : onSelectAll,
                          icon: const HyperIcon(Icons.select_all, size: 18),
                          child: const Text('全选'),
                        ),
                        if (selectedOrderIds.isNotEmpty)
                          HyperAction(
                            tone: HyperTone.text,
                            onPressed: onClearSelection,
                            icon: const HyperIcon(Icons.close, size: 18),
                            child: const Text('清空'),
                          ),
                      ],
                    ),
                  ),
                ),
                for (final order in orders) ...[
                  const HyperDivider(height: 1, indent: 48, endIndent: 16),
                  ReceiptSelectionRow(
                    name: _dateAndMeal(context, order, selectionRow: true),
                    number: order.orderNumber,
                    amount: order.amount,
                    selected: selectedOrderIds.contains(order.id),
                    onSelect: () => onToggleOrder(order),
                    detailsLabel: '查看订单详情',
                    onDetails: () => onOpenOrder(order),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

String _dateAndMeal(
  BuildContext context,
  Order order, {
  bool selectionRow = false,
}) {
  final narrow =
      MediaQuery.sizeOf(context).width <
      130 + MediaQuery.textScalerOf(context).scale(16) * 10;
  final date = DateTime.tryParse(order.orderDate ?? '');
  final label = date == null
      ? order.orderDate ?? '-'
      : narrow
      ? DateFormatter.formatInput(date)
      : DateFormatter.formatDisplay(date);
  final meal = DateFormatter.mealTimeToDisplayName(
    DateFormatter.mealTimeFromString(order.mealTime),
  );
  if (narrow && selectionRow) return '$label\n$meal'.trim();
  return '$label $meal'.trim();
}
