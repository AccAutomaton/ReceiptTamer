import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/utils/share_import_actions.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';

/// Share target type
enum ShareTargetType { order, invoice }

/// Result of share target selection
class ShareTargetResult {
  final ShareTargetType targetType;
  final List<SharedMediaItem> items;

  const ShareTargetResult({required this.targetType, required this.items});
}

/// Screen for selecting where to import shared files
class ShareTargetScreen extends ConsumerWidget {
  final List<SharedMediaItem> sharedItems;

  const ShareTargetScreen({super.key, required this.sharedItems});

  static const selectionBarKey = ValueKey<String>('share-target-selection-bar');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GlassPageScaffold(
      appBar: const HyperBar(title: Text('导入分享内容')),
      body: SafeArea(
        bottom: false,
        child: sharedItems.isEmpty
            ? EmptyState(
                icon: Icons.insert_drive_file_outlined,
                title: '没有可分享的文件',
                actionIcon: Icons.home_outlined,
                actionLabel: '返回首页',
                onAction: () => context.go('/'),
              )
            : LayoutBuilder(
                builder: (context, bounds) {
                  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                  final inline =
                      bounds.maxHeight < 365 ||
                      bounds.maxWidth < 345 ||
                      scale > 1.25;
                  final actions = _buildActions(context);
                  return FloatingOverlayLayout(
                    bottom: inline ? null : actions,
                    bodyBuilder: (context, padding) => CustomScrollView(
                      slivers: [
                        if (inline)
                          SliverToBoxAdapter(
                            child: AppCard(
                              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: actions,
                            ),
                          ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            inline
                                ? MediaQuery.paddingOf(context).bottom + 16
                                : padding.bottom,
                          ),
                          sliver: SliverList.builder(
                            itemCount: sharedItems.length,
                            itemBuilder: (_, index) =>
                                _FilePreviewCard(item: sharedItems[index]),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final service = ShareHandlerService();
    final images = service.filterByType(sharedItems, SharedMediaType.image);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Column(
      key: selectionBarKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (images.isNotEmpty) ...[
          AppButton(
            text: images.length == sharedItems.length
                ? '添加为订单 (${images.length} 个)'
                : '添加为订单 (${images.length} 个图片)',
            onPressed: () => _navigateToOrderEdit(context, images),
            icon: const HyperIcon(Icons.receipt_long),
          ),
          const SizedBox(height: 8),
        ],
        AppButton(
          text: '添加为发票 (${sharedItems.length} 个)',
          onPressed: () => _navigateToInvoiceEdit(context, sharedItems),
          type: images.isEmpty
              ? AppButtonType.primary
              : AppButtonType.secondary,
          icon: const HyperIcon(Icons.description),
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, bounds) {
            final abandon = HyperAction(
              tone: HyperTone.text,
              foregroundColor: Theme.of(context).colorScheme.error,
              onPressed: () async {
                final discard = await confirmAbandonSharedImport(
                  context,
                  pendingCount: sharedItems.length,
                );
                if (!discard || !context.mounted) return;
                service.clearPendingSharedMedia();
                context.go('/');
              },
              child: const Text('放弃全部'),
            );
            final later = HyperAction(
              tone: HyperTone.text,
              onPressed: () => context.go('/'),
              child: const Text('稍后处理'),
            );
            if (bounds.maxWidth < scale * 170 + 64) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [later, abandon],
              );
            }
            return Row(
              children: [
                Expanded(child: abandon),
                Expanded(child: later),
              ],
            );
          },
        ),
      ],
    );
  }

  void _navigateToOrderEdit(BuildContext context, List<SharedMediaItem> items) {
    logService.i(LogConfig.moduleUi, '导航到订单编辑页面: ${items.length} 个图片');
    // 当前文件在保存成功前继续留在待办队列，返回编辑页不会丢失。
    final firstItem = items.first;
    final remainingItems = items.skip(1).toList();

    context.go(
      '/orders/new?sharedPath=${Uri.encodeComponent(firstItem.path)}&remainingCount=${remainingItems.length}',
    );
  }

  void _navigateToInvoiceEdit(
    BuildContext context,
    List<SharedMediaItem> items,
  ) {
    logService.i(LogConfig.moduleUi, '导航到发票编辑页面: ${items.length} 个文件');
    // 当前文件在保存成功前继续留在待办队列，返回编辑页不会丢失。
    final firstItem = items.first;
    final remainingItems = items.skip(1).toList();

    context.go(
      '/invoices/new?sharedPath=${Uri.encodeComponent(firstItem.path)}&remainingCount=${remainingItems.length}',
    );
  }
}

class _FilePreviewCard extends StatelessWidget {
  const _FilePreviewCard({required this.item});

  final SharedMediaItem item;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final preview = item.isImage || item.isPdf;
    final fileName = path.posix.basename(item.path.replaceAll('\\\\', '/'));
    return AppCard(
      margin: const EdgeInsets.only(bottom: 8),
      onTap: !preview
          ? null
          : () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => item.isPdf
                    ? FullScreenPdfPreview(filePath: item.path)
                    : FullScreenImagePreview(imagePath: item.path),
              ),
            ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox.square(
              dimension: 56,
              child: ColoredBox(
                color: colors.surfaceContainerHighest,
                child: item.isImage
                    ? Image.file(
                        File(item.path),
                        fit: BoxFit.cover,
                        cacheWidth:
                            (112 * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                        errorBuilder: (_, _, _) =>
                            const HyperIcon(Icons.broken_image_outlined),
                      )
                    : Center(
                        child: item.isPdf
                            ? const DocumentGlyph(color: Color(0xFFEF5552))
                            : const HyperIcon(Icons.insert_drive_file_outlined),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(fileName, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 3),
                Text(
                  item.isImage
                      ? '图片'
                      : item.isPdf
                      ? 'PDF文件'
                      : '文件',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (preview) ...[
            const SizedBox(width: 8),
            HyperIcon(
              Icons.chevron_right_rounded,
              color: colors.onSurfaceVariant,
              size: 20,
            ),
          ],
        ],
      ),
    );
  }
}
