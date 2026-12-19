import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';

import 'glass_alert_dialog.dart';

/// Load the live link count before opening the dialog. Do not hold the ledger
/// lock while the user decides. Recheck the revision and record under the lock.
Future<bool?> confirmAndDeleteReceipt<T extends Object>(
  BuildContext context, {
  required T receipt,
  required int generation,
  required Future<List<int>> Function() relatedIds,
  required Future<T?> Function() reload,
  required Future<bool> Function() remove,
}) async {
  final revision = LedgerCoordinator.revision;
  final linked = (await relatedIds()).toSet().length;
  if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return null;
  final (kind, name, amount, rawDate, number, other) = switch (receipt) {
    Order o => ('订单', o.shopName, o.amount, o.orderDate, o.orderNumber, '张发票'),
    Invoice i => (
      '发票',
      i.sellerName,
      i.totalAmount,
      i.invoiceDate,
      i.invoiceNumber,
      '笔订单',
    ),
    _ => throw ArgumentError('未知单据类型'),
  };
  final date = DateTime.tryParse(rawDate ?? '');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return GlassAlertDialog(
        title: Text('删除$kind？'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  DateFormatter.formatAmount(amount),
                  style: theme.textTheme.titleLarge,
                ),
                if (date != null) Text(DateFormatter.formatDisplay(date)),
              ],
            ),
            if (name.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(name.trim(), style: theme.textTheme.titleMedium),
            ],
            if (linked > 0) ...[
              const SizedBox(height: 8),
              Text('将解除关联，保留 $linked $other。'),
            ],
            if (number.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '$kind号 ${number.trim()}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context, false),
            child: const Text(AppConstants.btnCancel),
          ),
          HyperAction(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
            onPressed: () => Navigator.pop(context, true),
            child: const Text(AppConstants.btnDelete),
          ),
        ],
      );
    },
  );

  if (confirmed != true || !context.mounted) return null;
  return LedgerCoordinator.run<bool?>(
    () async {
      if (!context.mounted) return null;
      if (await reload() != receipt) throw const LedgerChanged();
      if (!context.mounted) return null;
      return remove();
    },
    generation: generation,
    revision: revision,
  );
}
