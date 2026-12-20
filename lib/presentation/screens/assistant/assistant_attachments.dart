import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';

enum _PickSource {
  camera('拍照', Icons.camera_alt),
  photos('照片', Icons.image_outlined),
  files('文件', Icons.folder_open_outlined);

  const _PickSource(this.label, this.icon);
  final String label;
  final IconData icon;
}

Future<List<AssistantAttachment>> pickAssistantAttachments(
  BuildContext context,
) async {
  final source = await showGlassContentBottomSheet<_PickSource>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => SingleChildScrollView(
      child: Row(
        spacing: 10,
        children: [
          for (final source in _PickSource.values)
            Expanded(
              child: HyperAction(
                semanticLabel: source.label,
                tone: HyperTone.secondary,
                foregroundColor: Theme.of(sheet).colorScheme.onSurface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 15,
                ),
                minimumSize: const Size(48, 94),
                radius: 22,
                onPressed: () => Navigator.pop(sheet, source),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HyperIcon(source.icon, size: 29),
                    const SizedBox(height: 9),
                    FittedBox(fit: BoxFit.scaleDown, child: Text(source.label)),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return const [];
  if (source == _PickSource.photos) {
    final platform = ImagePickerPlatform.instance;
    // Keep the assistant's Photo Picker choice local to this request.
    final picker = platform is ImagePickerAndroid
        ? (ImagePickerAndroid()..useAndroidPhotoPicker = true)
        : platform;
    final images = await picker.getMultiImageWithOptions(
      options: const MultiImagePickerOptions(
        imageOptions: ImageOptions(requestFullMetadata: false),
      ),
    );
    return [for (final image in images) AssistantAttachment(image.path)];
  }
  if (source == _PickSource.camera) {
    final image = await ImagePicker().pickImage(
      source: ImageSource.camera,
      requestFullMetadata: false,
    );
    return [if (image != null) AssistantAttachment(image.path)];
  }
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

Future<void> previewAssistantAttachment(
  BuildContext context,
  AssistantAttachment attachment,
) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => attachment.isPdf
          ? FullScreenPdfPreview(filePath: attachment.path)
          : FullScreenImagePreview(imagePath: attachment.path),
    ),
  );
}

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
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            GlassActionTile(
              icon: Icons.visibility_outlined,
              color: FeatureIcon.jade,
              title: '预览原件',
              onTap: () => Navigator.pop(sheet, _FileAction.preview),
            ),
            if (!attachment.isPdf) ...[
              const SizedBox(height: 8),
              GlassActionTile(
                icon: Icons.receipt_long_outlined,
                title: '添加订单',
                onTap: () => Navigator.pop(sheet, _FileAction.order),
              ),
            ],
            const SizedBox(height: 8),
            GlassActionTile(
              icon: Icons.description_outlined,
              color: FeatureIcon.orange,
              title: '添加发票',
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
    await previewAssistantAttachment(context, attachment);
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
  });

  final List<AssistantAttachment> items;
  final ValueChanged<AssistantAttachment> onOpen;
  final ValueChanged<AssistantAttachment> onRemove;
  final VoidCallback? onNotifications;
  final bool notificationsEnabled;

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final file in items) {
      counts.update(file.name, (n) => n + 1, ifAbsent: () => 1);
    }
    String label(int index, AssistantAttachment file) =>
        counts[file.name] == 1 ? file.name : '附件 ${index + 1} · ${file.name}';
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '附件 · ${items.length} 份',
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (onNotifications != null)
              if (MediaQuery.textScalerOf(context).scale(14) > 20)
                HyperIconAction(
                  tooltip: '进度通知设置',
                  onPressed: onNotifications,
                  icon: HyperIcon(
                    notificationsEnabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined,
                  ),
                )
              else
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: onNotifications,
                  icon: HyperIcon(
                    notificationsEnabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_outlined,
                    size: 18,
                  ),
                  child: Text(notificationsEnabled ? '已开通知' : '进度通知'),
                ),
          ],
        ),
        const SizedBox(height: 8),
        AppCard(
          margin: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (index, file) in items.indexed) ...[
                if (index != 0)
                  HyperDivider(
                    height: 1,
                    indent: 52,
                    color: AppEntityTokens.borderFor(context),
                  ),
                HyperPreference(
                  tooltip: '预览原件或手工录入',
                  contentPadding: const EdgeInsets.only(left: 16, right: 6),
                  leading: DocumentGlyph(
                    color: file.isPdf
                        ? const Color(0xFFFF6240)
                        : const Color(0xFF2380EF),
                    format: file.isPdf ? 'PDF' : 'IMG',
                  ),
                  title: Text(
                    label(index, file),
                    style: theme.textTheme.bodyLarge,
                  ),
                  onTap: () => onOpen(file),
                  trailingAction: HyperIconAction(
                    tooltip: '移除${label(index, file)}',
                    onPressed: () => onRemove(file),
                    icon: const HyperIcon(Icons.close_rounded, size: 18),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
