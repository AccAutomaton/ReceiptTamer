import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/services/image_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';

import 'app_notice.dart';
import 'feature_icon.dart';
import 'glass_alert_dialog.dart';
import 'glass_bottom_sheet.dart';

enum _Source { camera, gallery, pdf }

typedef PickedReceiptFile = ({String path, bool isPdf});

Future<PickedReceiptFile?> pickReceiptFile(
  BuildContext context, {
  required bool invoice,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final source = await showGlassContentBottomSheet<_Source>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassActionTile(
              icon: Icons.camera_alt,
              color: FeatureIcon.slate,
              title: AppConstants.btnTakePhoto,
              onTap: () => Navigator.pop(sheet, _Source.camera),
            ),
            GlassActionTile(
              icon: Icons.photo_library,
              title: AppConstants.btnSelectFromGallery,
              onTap: () => Navigator.pop(sheet, _Source.gallery),
            ),
            if (invoice)
              GlassActionTile(
                icon: Icons.description_outlined,
                color: FeatureIcon.orange,
                title: AppConstants.btnSelectPDF,
                onTap: () => Navigator.pop(sheet, _Source.pdf),
              ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || source == null) return null;
  try {
    if (source == _Source.pdf) {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      final path = file?.files.singleOrNull?.path;
      if (path == null || path.isEmpty) {
        if (file != null && context.mounted) {
          AppNotice.error(context, '无法读取 PDF，请重新选择');
        }
        return null;
      }
      return (path: path, isPdf: true);
    }
    final images = ImageService();
    final file = source == _Source.camera
        ? await images.pickImageFromCamera()
        : await images.pickImageFromGallery();
    return file == null ? null : (path: file.path, isPdf: false);
  } catch (error) {
    if (!context.mounted) return null;
    final code = error is PlatformException ? error.code.toLowerCase() : '';
    if (source != _Source.pdf &&
        (code.contains('denied') ||
            code.contains('restricted') ||
            code.contains('permission'))) {
      await _showPermissionSettings(context, camera: source == _Source.camera);
      return null;
    }
    logService.e(
      LogConfig.moduleUi,
      '选择单据附件失败',
      error.runtimeType,
      StackTrace.current,
    );
    AppNotice.error(
      context,
      source == _Source.camera ? '无法打开相机，请从相册选择' : '选择附件失败，请重试',
    );
    return null;
  }
}

Future<void> _showPermissionSettings(
  BuildContext context, {
  required bool camera,
}) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (dialog) => GlassAlertDialog(
      title: Text(camera ? '未允许访问相机' : '未允许访问照片'),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        HyperAction(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('打开设置'),
        ),
      ],
    ),
  );
  if (open != true || !context.mounted) return;
  try {
    if (await openAppSettings()) return;
  } catch (e) {
    logService.w(LogConfig.moduleUi, '应用设置不可用 ${e.runtimeType}');
  }
  if (context.mounted) AppNotice.error(context, '请在系统设置中更改应用权限');
}
