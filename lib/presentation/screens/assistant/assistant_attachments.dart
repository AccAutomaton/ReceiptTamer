import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';

Future<List<AssistantAttachment>> pickAssistantAttachments() async {
  final result = await FilePicker.platform.pickFiles(
    allowMultiple: true,
    type: FileType.custom,
    allowedExtensions: AssistantAttachment.extensions,
    withData: false,
  );
  if (result == null) return const [];
  return [
    for (final file in result.files) AssistantAttachment(file.path ?? ''),
  ];
}

enum _FileAction { preview, order, invoice }

/// Returns true only when the original attachment was used in a saved record.
Future<bool> openAssistantAttachment(
  BuildContext context,
  AssistantAttachment attachment,
) async {
  final action = await showGlassContentBottomSheet<_FileAction>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              child: Text(
                attachment.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            GlassActionTile(
              icon: Icons.visibility_outlined,
              color: FeatureIcon.jade,
              title: '预览原件',
              subtitle: '仅在本机打开',
              onTap: () => Navigator.pop(sheet, _FileAction.preview),
            ),
            if (!attachment.isPdf) ...[
              const SizedBox(height: 8),
              GlassActionTile(
                icon: Icons.receipt_long_outlined,
                title: '添加订单',
                subtitle: '带上这张图片，核对后手工保存',
                onTap: () => Navigator.pop(sheet, _FileAction.order),
              ),
            ],
            const SizedBox(height: 8),
            GlassActionTile(
              icon: Icons.description_outlined,
              color: FeatureIcon.orange,
              title: '添加发票',
              subtitle: '带上这个文件，选择要关联的订单',
              onTap: () => Navigator.pop(sheet, _FileAction.invoice),
            ),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return false;
  if (!await File(attachment.path).exists()) {
    if (context.mounted) AppNotice.warning(context, '文件已不可用，请重新选择。');
    return false;
  }
  if (!context.mounted) return false;
  if (action == _FileAction.preview) {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => attachment.isPdf
            ? FullScreenPdfPreview(filePath: attachment.path)
            : FullScreenImagePreview(imagePath: attachment.path),
      ),
    );
    return false;
  }
  final target = action == _FileAction.order ? '/orders/new' : '/invoices/new';
  return await context.push<bool>(target, extra: attachment) == true;
}

class AssistantAttachments extends StatelessWidget {
  const AssistantAttachments({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onRemove,
    this.onNotifications,
    this.notificationsEnabled = false,
    this.autoSave = false,
  });

  final List<AssistantAttachment> items;
  final ValueChanged<AssistantAttachment> onOpen;
  final ValueChanged<AssistantAttachment> onRemove;
  final VoidCallback? onNotifications;
  final bool notificationsEnabled;
  final bool autoSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本机附件 · ${items.length} 份',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    autoSave ? '已开自动保存，输入“先看看”可仅预览' : '识别查重或手工录入',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (onNotifications != null)
              if (MediaQuery.textScalerOf(context).scale(14) > 20)
                IconButton(
                  tooltip: '进度通知设置',
                  onPressed: onNotifications,
                  icon: Icon(
                    notificationsEnabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined,
                  ),
                )
              else
                TextButton.icon(
                  onPressed: onNotifications,
                  icon: Icon(
                    notificationsEnabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined,
                    size: 18,
                  ),
                  label: Text(notificationsEnabled ? '已开通知' : '进度通知'),
                ),
          ],
        ),
        const SizedBox(height: 8),
        Material(
          color: AppEntityTokens.fillFor(context),
          borderRadius: BorderRadius.circular(AppRadii.card),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final file in items) ...[
                if (file != items.first)
                  Divider(
                    height: 1,
                    indent: 52,
                    color: AppEntityTokens.borderFor(context),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => onOpen(file),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 0, 16),
                          child: Row(
                            children: [
                              Icon(
                                file.isPdf
                                    ? Icons.picture_as_pdf_outlined
                                    : Icons.image_outlined,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  file.name,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '移除${file.name}',
                      onPressed: () => onRemove(file),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
