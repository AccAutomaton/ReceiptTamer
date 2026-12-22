import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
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
    return _picked([for (final image in images) image.path]);
  }
  if (source == _PickSource.camera) {
    final image = await ImagePicker().pickImage(
      source: ImageSource.camera,
      requestFullMetadata: false,
    );
    return image == null ? const [] : _picked([image.path]);
  }
  final result = await FilePicker.platform.pickFiles(
    allowMultiple: true,
    type: FileType.custom,
    allowedExtensions: AssistantAttachment.extensions,
    withData: false,
  );
  if (result == null) return const [];
  return _picked([for (final file in result.files) file.path ?? '']);
}

// Android gives the same original a new cache path on each pick. Hash once
// off the UI isolate, without keeping all selected images in memory.
Future<List<AssistantAttachment>> _picked(List<String> paths) async {
  if (paths.isEmpty) return const [];
  return Isolate.run(() async {
    final files = <AssistantAttachment>[];
    for (final path in paths) {
      final file = AssistantAttachment(path);
      if (file.supported) {
        try {
          final hash = await intakeDigest(path);
          if (hash.isNotEmpty) {
            files.add(file.recorded(hash));
            continue;
          }
        } on FileSystemException {
          // Let the user remove an unavailable item without losing the rest.
        }
      }
      files.add(file);
    }
    return files;
  });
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

/// The composer and sent messages share the browser. Only drafts expose edits.
typedef AttachmentItem = ({
  String name,
  bool pdf,
  String? path,
  String? issue,
  VoidCallback open,
  VoidCallback? remove,
});

String _label(List<AttachmentItem> items, int index) {
  final name = items[index].name;
  return items.indexWhere((f) => f.name == name) ==
          items.lastIndexWhere((f) => f.name == name)
      ? name
      : '附件 ${index + 1} · $name';
}

Future<void> showAttachmentList(
  BuildContext context,
  List<AttachmentItem> items, {
  VoidCallback? onClear,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final open = await showGlassContentBottomSheet<VoidCallback>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, refresh) {
        final theme = Theme.of(context);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '附件 · ${items.length} 份',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (onClear != null)
                    HyperAction(
                      tone: HyperTone.text,
                      foregroundColor: theme.colorScheme.error,
                      onPressed: () {
                        Navigator.pop(sheet);
                        onClear();
                      },
                      child: const Text('清空附件'),
                    )
                  else
                    HyperIconAction(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(sheet),
                      icon: const HyperIcon(Icons.close_rounded),
                    ),
                ],
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => HyperDivider(
                    height: 1,
                    indent: 66,
                    color: AppEntityTokens.borderFor(context),
                  ),
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final name = _label(items, i);
                    final remove = item.remove;
                    return HyperPreference(
                      contentPadding: const EdgeInsets.only(left: 10),
                      leading: _Thumbnail(item, size: 44),
                      title: Text(name, style: theme.textTheme.bodyLarge),
                      detail: item.issue == null
                          ? null
                          : Text(
                              item.issue!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                      onTap: item.issue != null
                          ? null
                          : () => Navigator.pop(sheet, item.open),
                      trailingAction: remove == null
                          ? null
                          : HyperIconAction(
                              tooltip: '移除$name',
                              onPressed: () {
                                remove();
                                if (items.length == 1) {
                                  Navigator.pop(sheet);
                                } else {
                                  refresh(() => items.removeAt(i));
                                }
                              },
                              icon: const HyperIcon(
                                Icons.close_rounded,
                                size: 19,
                              ),
                            ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
  if (context.mounted) open?.call();
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail(this.item, {required this.size});
  final AttachmentItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final path = item.path;
    final fallback = Center(
      child: DocumentGlyph(
        color: item.pdf ? const Color(0xFFFF6240) : const Color(0xFF2380EF),
        format: item.pdf ? 'PDF' : 'IMG',
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .25),
      child: ColoredBox(
        color: AppEntityTokens.subtleFillFor(context),
        child: SizedBox.square(
          dimension: size,
          child: item.pdf || path == null
              ? fallback
              : Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  cacheWidth: 160,
                  excludeFromSemantics: true,
                  frameBuilder: (_, child, frame, _) =>
                      frame == null ? fallback : child,
                  errorBuilder: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

class AssistantAttachments extends StatelessWidget {
  const AssistantAttachments({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onRemove,
    required this.onClear,
    required this.compact,
  });

  final List<AssistantAttachment> items;
  final ValueChanged<AssistantAttachment> onOpen;
  final ValueChanged<AssistantAttachment> onRemove;
  final VoidCallback onClear;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final files = [
      for (final file in items)
        (
          name: file.name,
          pdf: file.isPdf,
          path: file.path,
          issue: null,
          open: () => onOpen(file),
          remove: () => onRemove(file),
        ),
    ];
    final title = '附件 · ${files.length} 份';
    void browse() =>
        showAttachmentList(context, files.toList(), onClear: onClear);
    if (compact) {
      return HyperIconAction(
        tooltip: title,
        tone: HyperToolTone.tonal,
        onPressed: browse,
        icon: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '${files.length}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
      child: SizedBox(
        height: 70,
        child: Row(
          children: [
            Expanded(
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemExtent: 72,
                itemCount: files.length,
                itemBuilder: (context, i) {
                  final file = files[i];
                  final name = _label(files, i);
                  return Stack(
                    children: [
                      Positioned(
                        left: 0,
                        bottom: 0,
                        child: HyperAction(
                          semanticLabel: name,
                          onPressed: file.open,
                          padding: EdgeInsets.zero,
                          radius: 15,
                          tone: HyperTone.text,
                          child: _Thumbnail(file, size: 60),
                        ),
                      ),
                      Positioned(
                        top: -10,
                        right: -8,
                        child: HyperIconAction(
                          tooltip: '移除$name',
                          onPressed: file.remove,
                          size: 22,
                          backgroundColor: const Color(0xA6000000),
                          foregroundColor: Colors.white,
                          icon: const HyperIcon(Icons.close_rounded, size: 14),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 94,
              child: HyperAction(
                semanticLabel: title,
                onPressed: browse,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                tone: HyperTone.text,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      Text(title),
                      const SizedBox(width: 2),
                      const HyperIcon(Icons.chevron_right_rounded, size: 15),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
