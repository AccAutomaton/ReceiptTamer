import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';

import '../widgets/common/app_notice.dart';
import '../widgets/common/glass_alert_dialog.dart';

/// Requires an explicit second decision before discarding a pending share
/// import queue.
Future<bool> confirmAbandonSharedImport(
  BuildContext context, {
  required int pendingCount,
  bool all = true,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => GlassAlertDialog(
      title: Text(all ? '放弃全部待处理文件？' : '放弃选中的 $pendingCount 个文件？'),
      content: Text('将移除 $pendingCount 个待处理文件。已保存的订单或发票不受影响。'),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('继续保留'),
        ),
        HyperAction(
          onPressed: () => Navigator.pop(dialogContext, true),
          backgroundColor: Theme.of(context).colorScheme.error,
          child: Text(all ? '放弃全部' : '放弃所选'),
        ),
      ],
    ),
  );

  return confirmed == true;
}

enum _Next { more, later, discard }

void leaveShareQueue(BuildContext context) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go('/');
  }
}

Future<void> discardSharedItems(
  BuildContext context,
  List<SharedMediaItem> items,
) async {
  final service = ShareHandlerService();
  final confirmed = await confirmAbandonSharedImport(
    context,
    pendingCount: items.length,
    all: items.length == service.pendingSharedMedia?.length,
  );
  if (!confirmed || !context.mounted) return;
  final removed = await service.removeItems(items);
  if (!context.mounted) return;
  if (!removed) {
    AppNotice.warning(context, '部分文件未能移除，请重试');
  } else if (!service.hasPendingSharedMedia) {
    leaveShareQueue(context);
  }
}

/// The queue owns the sequence. A completed editor never remains behind the
/// continuation dialog, even if it is dismissed with system back.
Future<void> importSharedItems(
  BuildContext context,
  List<SharedMediaItem> items, {
  required bool invoice,
}) async {
  final service = ShareHandlerService();
  final target = invoice ? '发票' : '订单';
  final route = invoice ? '/invoices/new' : '/orders/new';
  for (final (i, item) in items.indexed) {
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
    final used = await context.push<bool>(
      Uri(
        path: route,
        queryParameters: {'remainingCount': '${items.length - i - 1}'},
      ).toString(),
      extra: item,
    );
    if (used == null) return;
    if (!used) {
      if (context.mounted) AppNotice.info(context, '已保存替换的文件，原件仍在待办中');
      return;
    }
    final removed = await service.completePendingSharedMedia(item.path);
    if (!context.mounted) return;
    if (!removed) {
      AppNotice.warning(context, '$target已保存，待办未能移除，请勿重复录入');
      return;
    }
    final pending = service.pendingSharedMedia;
    if (pending == null || pending.isEmpty) {
      leaveShareQueue(context);
      return;
    }
    final remaining = items.length - i - 1;
    if (remaining == 0) return;
    final choice = await showDialog<_Next>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        title: Text('继续添加$target？'),
        content: Text(invoice ? '还剩 $remaining 个文件' : '还剩 $remaining 张图片'),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            foregroundColor: Theme.of(dialog).colorScheme.error,
            onPressed: () => Navigator.pop(dialog, _Next.discard),
            child: Text(pending.length == remaining ? '放弃全部' : '放弃本批'),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialog, _Next.later),
            child: const Text('稍后处理'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialog, _Next.more),
            child: const Text('继续添加'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (choice == _Next.more) continue;
    if (choice == _Next.later) leaveShareQueue(context);
    if (choice == _Next.discard) {
      await discardSharedItems(context, items.skip(i + 1).toList());
    }
    return;
  }
}
