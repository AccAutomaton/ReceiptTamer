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
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

/// Checks coverage for the date-based export route. The same invoice may
/// connect orders outside the chosen period, which require explicit consent.
class ReimbursementCheckScreen extends ConsumerWidget {
  const ReimbursementCheckScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(reimbursementProvider);
    final notifier = ref.read(reimbursementProvider.notifier);
    final noRange =
        !state.isLoading &&
        (!state.hasRange ||
            state.rangeOrders.isEmpty ||
            state.errorMessage != null);
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('检查关联'),
        actions: [
          if (state.hasRange)
            HyperIconAction(
              tooltip: '重新检查',
              onPressed: state.isLoading ? null : notifier.refresh,
              icon: const HyperIcon(Icons.refresh),
            ),
        ],
      ),
      body: FloatingOverlayLayout(
        overlayPadding: const EdgeInsets.all(6),
        bottom: noRange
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
              ),
        bodyBuilder: (context, padding) =>
            _CheckContent(state: state, notifier: notifier, padding: padding),
      ),
    );
  }
}

class _CheckContent extends StatelessWidget {
  const _CheckContent({
    required this.state,
    required this.notifier,
    required this.padding,
  });
  final ReimbursementState state;
  final ReimbursementNotifier notifier;
  final EdgeInsets padding;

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
    final rangeAmount = state.rangeOrders.fold<double>(
      0,
      (total, order) => total + order.amount,
    );
    final error = state.errorMessage != null;
    final missing = state.unlinkedOrders;
    final outside = state.closureOrders.where(
      (order) => state.outOfRangeOrderIds.contains(order.id),
    );
    final count = state.outOfRangeOrderIds.length;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          sliver: SliverList.list(
            children: [
              if (state.hasRange) ...[
                Semantics(
                  label: '日期范围',
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: [
                      Text(
                        '${DateFormatter.formatInput(state.startDate!)} —',
                        style: theme.textTheme.bodyLarge,
                      ),
                      Text(
                        DateFormatter.formatInput(state.endDate!),
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Semantics(
                  label: '范围内实付',
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        DateFormatter.formatAmount(rangeAmount),
                        style: AppTypography.amount(context, fontSize: 40),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${state.rangeOrders.length} 笔订单 · ${state.invoiceIds.length} 张发票',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
              ],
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
                          title: const Text('包含范围外关联订单'),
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
                          '含范围外订单的实付合计',
                          DateFormatter.formatAmount(state.totalAmount),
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
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverList.builder(
              itemCount: missing.length,
              itemBuilder: (context, i) => AppCard(
                padding: EdgeInsets.zero,
                margin: const EdgeInsets.only(bottom: 8),
                child: _order(context, missing[i]),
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
