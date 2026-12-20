import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/providers/reimbursement_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

/// Checks coverage for the date-based export route. The same invoice may
/// connect orders outside the chosen period, which require explicit consent.
class ReimbursementCheckScreen extends ConsumerStatefulWidget {
  const ReimbursementCheckScreen({super.key});

  @override
  ConsumerState<ReimbursementCheckScreen> createState() =>
      _ReimbursementCheckScreenState();
}

class _ReimbursementCheckScreenState
    extends ConsumerState<ReimbursementCheckScreen> {
  // Keep the disclosure and scroll position across the two layouts.
  final _contentKey = GlobalKey();

  Future<void> _chooseRange() async {
    final state = ref.read(reimbursementProvider);
    final range = await LedgerRangePicker.dates(
      context,
      initialStartDate: state.startDate,
      initialEndDate: state.endDate,
    );
    if (!mounted || range == null) return;
    await ref
        .read(reimbursementProvider.notifier)
        .initializeRange(range.startDate, range.endDate);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(reimbursementProvider);
    final notifier = ref.read(reimbursementProvider.notifier);
    final noRange =
        !state.isLoading &&
        (!state.hasRange ||
            state.rangeOrders.isEmpty ||
            state.errorMessage != null);
    final size = MediaQuery.sizeOf(context);
    final split =
        size.width >= 480 &&
        size.height < 490 &&
        state.hasRange &&
        !state.isLoading &&
        !noRange;
    final action = noRange
        ? AppButton(
            text: '返回选择范围',
            isFullWidth: true,
            onPressed: () => context.go('/export'),
          )
        : AppButton(
            key: const ValueKey('continue_reimbursement_build'),
            text: state.isLoading ? '正在检查' : '下一步',
            isFullWidth: true,
            isLoading: state.isLoading,
            onPressed: state.canContinue
                ? () => context.push('/export/options')
                : null,
          );
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('检查关联'),
        actions: [
          HyperIconAction(
            tooltip: '选择核对日期',
            onPressed: state.isLoading ? null : _chooseRange,
            icon: const HyperIcon(Icons.calendar_month),
          ),
          if (state.hasRange)
            HyperIconAction(
              tooltip: '重新检查',
              onPressed: state.isLoading ? null : notifier.refresh,
              icon: const HyperIcon(Icons.refresh),
            ),
        ],
      ),
      body: split
          ? SafeArea(
              top: false,
              bottom: false,
              child: Row(
                children: [
                  SizedBox(
                    width: (size.width * .4).clamp(184.0, 328.0),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 6, 12),
                        child: Column(
                          children: [
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, box) => FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: SizedBox(
                                    width: box.maxWidth,
                                    child: MediaQuery.withClampedTextScaling(
                                      maxScaleFactor: 1.4,
                                      child: _RangeSummary(
                                        state,
                                        compact: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.45,
                              child: action,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ScrollEdgeFog(
                      showTop: false,
                      bottomHeight:
                          MediaQuery.viewPaddingOf(context).bottom + 8,
                      child: _CheckContent(
                        key: _contentKey,
                        state: state,
                        notifier: notifier,
                        split: true,
                        padding: EdgeInsets.only(
                          bottom: MediaQuery.viewPaddingOf(context).bottom,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : FloatingOverlayLayout(
              overlayPadding: const EdgeInsets.all(6),
              bottom: action,
              bodyBuilder: (context, padding) => _CheckContent(
                key: _contentKey,
                state: state,
                notifier: notifier,
                padding: padding,
              ),
            ),
    );
  }
}

class _RangeSummary extends StatelessWidget {
  const _RangeSummary(this.state, {this.compact = false});
  final ReimbursementState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = DateFormatter.formatInput(state.startDate!);
    final end = DateFormatter.formatInput(state.endDate!);
    final amount = state.rangeOrders.fold<double>(
      0,
      (total, order) => total + order.amount,
    );
    final dates = start == end ? start : '$start — $end';
    final includeOutside =
        state.canContinue && state.outOfRangeOrderIds.isNotEmpty;
    final orderCount = includeOutside
        ? state.closureOrders.length
        : state.rangeOrders.length;
    final count = Text(
      '$orderCount 笔订单 · ${state.invoiceIds.length} 张发票',
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: '日期范围',
          child: compact
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(dates, style: theme.textTheme.bodyLarge),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  children: [
                    if (start != end)
                      Text('$start —', style: theme.textTheme.bodyLarge),
                    Text(end, style: theme.textTheme.bodyLarge),
                  ],
                ),
        ),
        if (includeOutside)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '范围内 ${state.rangeOrders.length} 笔 · ${DateFormatter.formatAmount(amount)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        SizedBox(height: compact ? 4 : 10),
        Semantics(
          label: includeOutside ? '含范围外订单的实付合计' : '范围内实付',
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              DateFormatter.formatAmount(
                includeOutside ? state.totalAmount : amount,
              ),
              style: AppTypography.amount(context, fontSize: compact ? 32 : 40),
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (compact) FittedBox(fit: BoxFit.scaleDown, child: count) else count,
      ],
    );
  }
}

class _CheckContent extends StatelessWidget {
  const _CheckContent({
    super.key,
    required this.state,
    required this.notifier,
    required this.padding,
    this.split = false,
  });
  final ReimbursementState state;
  final ReimbursementNotifier notifier;
  final EdgeInsets padding;
  final bool split;

  LedgerDateRange? get _range => state.hasRange
      ? LedgerDateRange(startDate: state.startDate!, endDate: state.endDate!)
      : null;

  Future<void> _open(
    BuildContext context,
    String path, {
    LedgerDateRange? range,
  }) async {
    final revision = LedgerCoordinator.revision;
    await context.push(path, extra: range);
    if (context.mounted && LedgerCoordinator.revision != revision) {
      await notifier.refresh();
    }
  }

  Widget _order(BuildContext context, Order order) {
    final meal = DateFormatter.mealTimeFromString(order.mealTime);
    return RelatedReceipt(
      title: order.shopName.isEmpty ? '未知商家' : order.shopName,
      mark: LedgerMark.forMeal(order.mealTime),
      amount: DateFormatter.formatAmount(order.amount),
      metadata: [
        order.orderDate ?? '未填写日期',
        if (meal != null) DateFormatter.mealTimeToDisplayName(meal),
        if (order.orderNumber.isNotEmpty) '#${order.orderNumber}',
      ].join('  '),
      onTap: order.id == null
          ? null
          : () => _open(context, '/orders/${order.id}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (state.isLoading) return const Center(child: HyperProgress());
    final theme = Theme.of(context);
    final error = state.errorMessage != null;
    final missing = state.unlinkedOrders;
    final outside = state.closureOrders.where(
      (order) => state.outOfRangeOrderIds.contains(order.id),
    );
    final count = state.outOfRangeOrderIds.length;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: split || !state.hasRange
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                  child: _RangeSummary(state),
                ),
        ),
        SliverPadding(
          padding: split
              ? const EdgeInsets.fromLTRB(6, 6, 12, 0)
              : const EdgeInsets.fromLTRB(16, 18, 16, 0),
          sliver: SliverList.list(
            children: [
              AppCard(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (error)
                      const _Status(
                        icon: Icons.error_outline,
                        title: '加载失败',
                        warning: true,
                      )
                    else if (!state.hasRange)
                      const _Status(
                        icon: Icons.date_range_outlined,
                        title: '未选择日期范围',
                      )
                    else if (state.rangeOrders.isEmpty)
                      const _Status(
                        icon: Icons.inbox_outlined,
                        title: '范围内没有订单',
                      )
                    else ...[
                      if (missing.isEmpty)
                        const _Status(
                          icon: Icons.check_circle_outline,
                          title: '订单均已关联',
                        )
                      else ...[
                        _Status(
                          icon: Icons.link_off,
                          title: '${missing.length} 笔订单未关联发票',
                          warning: true,
                        ),
                        HyperPreference(
                          title: const Text('待关联发票订单'),
                          trailing: const HyperIcon(Icons.chevron_right),
                          onTap: () => _open(
                            context,
                            '/invoice-assistant',
                            range: _range,
                          ),
                        ),
                        HyperPreference(
                          title: const Text('单独导出用餐证明'),
                          trailing: const HyperIcon(Icons.chevron_right),
                          onTap: () => _open(
                            context,
                            '/export/meal-proof',
                            range: _range,
                          ),
                        ),
                      ],
                      const HyperDivider(height: 1, indent: 16, endIndent: 16),
                      if (count == 0)
                        const _Status(icon: Icons.done_all, title: '无范围外订单')
                      else ...[
                        HyperDisclosure(
                          title: Text('范围外关联订单 $count 笔'),
                          children: [
                            for (final order in outside) _order(context, order),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Text(
                            '同票订单需一起导出，日期范围保持不变。',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        HyperToggleRow.check(
                          value: state.closureAccepted,
                          onChanged: notifier.setClosureAccepted,
                          title: const FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text('包含范围外关联订单'),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              if (state.canContinue) ...[
                const SizedBox(height: 12),
                AppCard(
                  margin: EdgeInsets.zero,
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (count > 0)
                        ReceiptFact(
                          '范围外 $count 笔实付',
                          DateFormatter.formatAmount(
                            outside.fold<double>(
                              0,
                              (total, order) => total + order.amount,
                            ),
                          ),
                        ),
                      const HyperPreference(
                        leading: HyperIcon(Icons.folder_open),
                        title: Text('默认导出用餐证明、发票和用餐明细。'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (missing.isNotEmpty && !error)
          SliverPadding(
            padding: split
                ? const EdgeInsets.fromLTRB(6, 12, 12, 0)
                : const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: AppEntityTokens.fillFor(context),
                borderRadius: BorderRadius.circular(AppRadii.card),
              ),
              sliver: SliverList.separated(
                itemCount: missing.length,
                itemBuilder: (context, i) => _order(context, missing[i]),
                separatorBuilder: (_, _) =>
                    const HyperDivider(height: 1, indent: 64, endIndent: 16),
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: padding.bottom + 16)),
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({
    required this.icon,
    required this.title,
    this.warning = false,
  });
  final IconData icon;
  final String title;
  final bool warning;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return HyperPreference(
      leading: HyperIcon(icon, color: warning ? scheme.error : scheme.primary),
      title: Text(title),
    );
  }
}
