import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/journal.dart';
import '../../../application/assistant/pair_selection.dart';
import '../../../application/assistant/pairing.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_preference.dart';
import '../../hyper/hyper_toggle.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/glass_bottom_sheet.dart';

String _money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';
String _bill(int id) => id < 0 ? '附件 ${-id}' : '发票 #$id';
String _order(int id) => id < 0 ? '附件 ${-id}' : '订单 #$id';

class PairReviewCard extends StatelessWidget {
  const PairReviewCard({
    super.key,
    required this.preview,
    required this.selection,
    required this.onToggle,
  });

  final PairPreview preview;
  final PairSelection selection;
  final ValueChanged<PairChoice>? onToggle;

  Future<void> _all(BuildContext context) async {
    final result = await showGlassContentBottomSheet<PairChoice>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          _BillHeader(preview.invoice),
          for (final choice in preview.choices)
            _option(choice, (selected) => Navigator.pop(sheet, selected)),
        ],
      ),
    );
    if (context.mounted && result != null) onToggle?.call(result);
  }

  Widget _option(PairChoice choice, ValueChanged<PairChoice>? action) {
    final id = preview.invoice.key;
    final owner = selection.owner(id, choice);
    return _OrderGroup(
      choice: choice,
      owner: owner,
      chosen: selection.selected[id] == choice,
      onTap: onToggle == null || action == null || owner != null
          ? null
          : () => action(choice),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = preview.invoice.key;
    final primary = selection.selected[id] ?? preview.choices.firstOrNull;
    final warnings = [
      if (preview.historyConflict) '该销售方对应多家店，请核对门店',
      if (preview.overlap) '订单与其他票重合，限选一次',
      if (preview.hasHistoricalAlternative) '在库订单另有组合',
      if (!preview.complete) '部分组合未检查',
    ];
    return AppCard(
      margin: const EdgeInsets.only(top: 10),
      padding: EdgeInsets.fromLTRB(
        14,
        14,
        14,
        preview.choices.length > 1 ? 2 : 14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BillHeader(preview.invoice),
          if (warnings.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                warnings.join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (selection.preselected.contains(id))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '店铺授权预选，点按可取消',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          if (primary == null)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text('暂无匹配订单，可保留待关联状态'),
            )
          else
            _option(primary, onToggle),
          if (preview.choices.length > 1)
            HyperPreference(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('查看全部 ${preview.choices.length} 个组合'),
              trailing: const HyperIcon(Icons.chevron_right_rounded),
              onTap: () => _all(context),
            ),
        ],
      ),
    );
  }
}

class _BillHeader extends StatelessWidget {
  const _BillHeader(this.bill);
  final PairItem bill;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(_bill(bill.key), style: text.titleMedium),
            Text(_money(bill.cents), style: text.titleLarge),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (bill.name.isNotEmpty) Text(bill.name, style: text.bodyMedium),
            Text(DateFormatter.formatStorage(bill.date), style: text.bodySmall),
          ],
        ),
      ],
    );
  }
}

class _OrderGroup extends StatelessWidget {
  const _OrderGroup({
    required this.choice,
    this.chosen = false,
    this.owner,
    this.onTap,
  });
  final PairChoice choice;
  final bool chosen;
  final int? owner;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final colors = theme.colorScheme;
    final orders = choice.orders;
    final paid = orders.fold<int>(0, (total, o) => total + o.cents);
    final known = orders.every((o) => o.basis != null);
    final invalid = orders.any(
      (o) => o.basis == null && (o.billable != null || o.delivery != null),
    );
    final basis = known
        ? orders.fold<int>(0, (sum, o) => sum + o.basis!)
        : null;
    final fee = orders.every((o) => o.delivery != null)
        ? orders.fold<int>(0, (sum, o) => sum + o.delivery!)
        : null;
    final delta = basis == null ? null : basis - (paid - choice.gap);
    final basisName = orders.every((o) => o.billable != null)
        ? '可开票额'
        : fee != null
        ? '扣除配送费后'
        : '核算金额';
    final evidence = [
      if (basis != null) '$basisName ${_money(basis)}',
      if (fee != null && !invalid) '配送费 ${_money(fee)}',
      if (delta == 0) '与票面一致',
      if (choice.history > 0) '历史关联 ${choice.history} 张发票',
      if (choice.typical) '同笔数、同差额',
    ];
    final risk = invalid
        ? '实付、配送费或可开票额有冲突'
        : delta != null && delta != 0
        ? '$basisName${delta > 0 ? "高" : "低"}于票面 ${_money(delta.abs())}'
        : delta == null && choice.gap > 0
        ? '差额原因待核实'
        : null;
    final accent = text.titleSmall?.copyWith(
      color: chosen ? colors.primary : colors.onSurface,
    );
    final muted = text.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    return MergeSemantics(
      child: AppCard(
        onTap: onTap,
        backgroundColor: chosen
            ? colors.primary.withValues(alpha: .1)
            : AppEntityTokens.subtleFillFor(context),
        margin: const EdgeInsets.only(top: 10),
        borderRadius: BorderRadius.circular(18),
        padding: EdgeInsets.fromLTRB(12, onTap != null ? 2 : 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${orders.first.name} · ${orders.length} 笔',
                    style: text.titleMedium,
                  ),
                ),
                if (owner != null)
                  const HyperIcon(Icons.lock_outline, size: 20)
                else if (onTap != null)
                  HyperCheck(value: chosen, onChanged: (_) => onTap!()),
              ],
            ),
            if (onTap == null) const SizedBox(height: 6),
            for (final order in orders)
              Wrap(
                spacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${_order(order.key)}  ${DateFormatter.formatStorage(order.date)}',
                    style: muted,
                  ),
                  Text(_money(order.cents), style: text.bodyMedium),
                ],
              ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Text('实付 ${_money(paid)}', style: accent),
                Text('差额 ${_money(choice.gap)}', style: accent),
              ],
            ),
            if (evidence.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(evidence.join(' · '), style: muted),
              ),
            if (risk != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  risk,
                  style: muted?.copyWith(
                    color: invalid || delta != null ? colors.error : null,
                  ),
                ),
              ),
            if (owner != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('订单已用于${_bill(owner!)}', style: text.bodyMedium),
              ),
          ],
        ),
      ),
    );
  }
}

/// Derived from the committed plan, never from a fresh ledger query.
class PairSaveCounts {
  PairSaveCounts(JournalPlan plan) {
    final accepted = plan.accepted.values;
    invoices = accepted.where((d) => d.isInvoice).length;
    orders = accepted.length - invoices;
    links = plan.selected.values.fold<int>(0, (s, c) => s + c.orders.length);
    pending = invoices - plan.selected.keys.where((key) => key < 0).length;
    remaining = plan.drafts.length - accepted.length;
  }

  late final int invoices, orders, links, pending, remaining;

  String get message {
    final saved = [
      if (orders > 0) '$orders 笔订单',
      if (invoices > 0) '$invoices 张发票',
    ];
    return [
      if (saved.isNotEmpty) '已保存 ${saved.join('、')}。',
      if (links > 0) '已关联 $links 笔订单。',
      if (pending > 0) '$pending 张新发票待关联。',
      if (remaining > 0) '另有 $remaining 份留在待办。',
    ].join();
  }
}

class PairSaveSummary extends StatelessWidget {
  const PairSaveSummary({
    super.key,
    required this.plan,
    required this.previews,
  });
  final JournalPlan plan;
  final List<PairPreview> previews;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final accepted = plan.accepted.values;
    final PairSaveCounts(:orders, :invoices, :links, :pending, :remaining) =
        PairSaveCounts(plan);
    int total(bool invoices) => accepted
        .where((d) => d.isInvoice == invoices)
        .fold<int>(0, (sum, d) => sum + d.amountCents!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (orders > 0) Text('新增订单 $orders 笔 · 实付 ${_money(total(false))}'),
        if (invoices > 0) Text('新增发票 $invoices 张 · 票面 ${_money(total(true))}'),
        if (links > 0) Text('建立 $links 条关联'),
        if (pending > 0) Text('$pending 张新发票保留待关联'),
        if (remaining > 0) Text('另有 $remaining 份保留在草稿中'),
        for (final preview in previews)
          if (plan.selected[preview.invoice.key] case final choice?) ...[
            const SizedBox(height: 14),
            _BillHeader(preview.invoice),
            if (plan.preselected.contains(preview.invoice.key))
              const Text('店铺授权预选'),
            _OrderGroup(choice: choice),
          ],
        const SizedBox(height: 12),
        if (links > 0) Text('仅关联所选组合。人工选择用于本机核对匹配准确性。', style: text.bodySmall),
        Text('30 天内可从操作历史撤销。后续手工修改受保护。', style: text.bodySmall),
      ],
    );
  }
}
