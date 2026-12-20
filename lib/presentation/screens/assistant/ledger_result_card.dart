import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';

/// The model never supplies these rows. Selection, copying and rewind use
/// the same answer's plain text, available from the header or by long press.
class LedgerResultCard extends StatelessWidget {
  const LedgerResultCard({
    super.key,
    required this.listing,
    this.wide = false,
    required this.onOpen,
    required this.onFollow,
    required this.onOriginal,
  });

  final LedgerListing listing;
  final bool wide;
  final ValueChanged<LedgerLink> onOpen;
  final ValueChanged<LedgerStep> onFollow;
  final VoidCallback onOriginal;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final count = '${listing.count} ${listing.invoice ? '张' : '笔'}';
    final shops = listing.shopCount;
    final heading = Text(listing.title, style: text.titleMedium);
    final countLabel = Text(
      shops == 0 ? count : '$count · $shops 家 · 实付降序',
      style: text.bodyMedium,
    );
    final total = _money(context, listing.cents, total: true);
    return AppCard(
      semanticContainer: false,
      padding: EdgeInsets.zero,
      margin: EdgeInsets.zero,
      onLongPress: onOriginal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, wide ? 2 : 8, 6, wide ? 2 : 0),
            child: Row(
              children: [
                Expanded(
                  child: wide && listing.count > 1
                      ? Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [heading, countLabel, total],
                        )
                      : heading,
                ),
                HyperIconAction(
                  tooltip: '查询原文与操作',
                  onPressed: onOriginal,
                  icon: const HyperIcon(Icons.more_horiz_rounded),
                ),
              ],
            ),
          ),
          if (!wide && listing.count > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [countLabel, total],
              ),
            ),
          for (final (index, row) in listing.lines.indexed) ...[
            _divider,
            _line(context, index, row),
          ],
          if (listing.pages > 1) ...[
            _divider,
            _navigation(context),
          ] else
            const SizedBox(height: 4),
        ],
      ),
    );
  }

  static const _divider = Padding(
    padding: EdgeInsets.symmetric(horizontal: 16),
    child: HyperDivider(height: 1),
  );

  Widget _money(BuildContext context, int cents, {bool total = false}) {
    final theme = Theme.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        DateFormatter.formatAmount(cents / 100),
        style: total ? theme.textTheme.titleLarge : theme.textTheme.titleSmall,
      ),
    );
  }

  Widget _line(BuildContext context, int index, LedgerLine row) {
    final theme = Theme.of(context);
    final amount = _money(context, row.cents);
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final width =
            DateFormatter.formatAmount(row.cents / 100).length *
            scaler.scale(10);
        final stacked = box.maxWidth < 89 + width + scaler.scale(15) * 7;
        final action = row.shop;
        return HyperPreference(
          onTap: action != null
              ? () => onFollow(action)
              : () => onOpen(row.link!),
          leading: SizedBox(
            width: 16,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${index + 1}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          title: Text(row.name, style: theme.textTheme.bodyLarge),
          detail: Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (row.detail case final detail?) Text(detail),
              if (row.linked case final linked?) Text(linked ? '已关联' : '未关联'),
              if (stacked) amount,
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!stacked) amount,
              const HyperIcon(Icons.chevron_right_rounded),
            ],
          ),
        );
      },
    );
  }

  Widget _navigation(BuildContext context) {
    Widget control(LedgerStep? step, String title) => Expanded(
      child: HyperAction(
        tone: HyperTone.text,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        onPressed: step == null ? null : () => onFollow(step),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(title)),
      ),
    );
    return Row(
      children: [
        control(listing.previous, '上一页'),
        Text(
          '${listing.number} / ${listing.pages}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        control(listing.next, '下一页'),
      ],
    );
  }
}
