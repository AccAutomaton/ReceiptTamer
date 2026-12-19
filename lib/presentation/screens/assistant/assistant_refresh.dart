import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/ledger_refresh.dart';
import '../../widgets/common/app_notice.dart';

/// Refresh is separate from the transaction. A failed repaint must not re-run
/// a receipt or make an already committed action look safe to resubmit.
Future<void> refreshLedger(
  BuildContext context, {
  ProviderContainer? owner,
}) async {
  if (owner == null && !context.mounted) return;
  final container = owner ?? ProviderScope.containerOf(context, listen: false);
  if (!await refreshLedgerProviders(container) && context.mounted) {
    AppNotice.warning(context, '账本已更新，请下拉刷新列表。');
  }
}
