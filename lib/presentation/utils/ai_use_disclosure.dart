import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';

import '../../data/models/llm_backend.dart';
import '../../data/services/ai_use_disclosure_service.dart';
import '../widgets/common/app_notice.dart';
import '../widgets/common/feature_icon.dart';
import '../widgets/common/glass_alert_dialog.dart';
import '../widgets/common/glass_bottom_sheet.dart';

enum AiAnalysisChoice { manual, local, cloud }

enum CloudUploadContent { orderImage, orderText, invoiceImage, invoiceText }

Future<AiAnalysisChoice?> showAiAnalysisChoiceDialog(BuildContext context) {
  return showGlassContentBottomSheet<AiAnalysisChoice>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '选择录入方式',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
            ),
            GlassActionTile(
              icon: Icons.edit_note,
              title: '手动填写',
              onTap: () => Navigator.pop(sheet, AiAnalysisChoice.manual),
            ),
            GlassActionTile(
              icon: Icons.phone_android,
              color: FeatureIcon.jade,
              title: '本机识别',
              onTap: () => Navigator.pop(sheet, AiAnalysisChoice.local),
            ),
            GlassActionTile(
              icon: Icons.cloud_outlined,
              color: FeatureIcon.indigo,
              title: '云端识别',
              value: '授权后上传，可能收费',
              onTap: () => Navigator.pop(sheet, AiAnalysisChoice.cloud),
            ),
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(sheet),
              child: const Text('返回'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<bool> confirmCloudUploadIfNeeded(
  BuildContext context, {
  required LlmBackendConfig config,
  required CloudUploadContent content,
}) async {
  if (config.backendType != LlmBackendType.openAiCompatible) return true;

  final id = config.connectionId;
  final endpoint = config.cloud.endpoint;
  final destination = Uri.tryParse(endpoint);
  final image =
      content == CloudUploadContent.orderImage ||
      content == CloudUploadContent.invoiceImage;
  if (id == null ||
      id.isEmpty ||
      !config.cloud.isConfigured ||
      destination == null ||
      destination.scheme != 'https' ||
      destination.host.isEmpty ||
      destination.userInfo.isNotEmpty ||
      destination.hasQuery ||
      destination.hasFragment ||
      (image && !config.cloud.isMultimodal)) {
    AppNotice.warning(context, '请在模型管理中检查供应商连接和模型能力。');
    return false;
  }

  final service = AiUseDisclosureService();
  try {
    if (await service.hasRecognitionConsent(id, image: image)) return true;
  } catch (_) {
    if (context.mounted) AppNotice.error(context, '无法读取识别授权，本次未上传。');
    return false;
  }
  if (!context.mounted) return false;

  final allowed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => GlassAlertDialog(
      title: const Text('确认云端上传'),
      scrollable: true,
      content: Text(
        '本次会把${_contentDescription(content)}发送到\n\n'
        '$endpoint\n${config.cloud.modelName}\n\n'
        '${_privacyDescription(content)}可能产生费用。\n\n'
        '确认后，当前连接可继续识别订单和发票的${image ? "图片" : "文字"}。可在「断开连接」中仅撤销上传授权。',
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        HyperAction(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('确认并上传'),
        ),
      ],
    ),
  );
  if (allowed != true) return false;

  try {
    await service.rememberRecognitionConsent(id, image: image);
    return true;
  } catch (_) {
    if (context.mounted) AppNotice.error(context, '无法保存识别授权，本次未上传。');
    return false;
  }
}

String _contentDescription(CloudUploadContent content) {
  return switch (content) {
    CloudUploadContent.orderImage => '订单图片',
    CloudUploadContent.orderText => '从订单图片识别出的文字',
    CloudUploadContent.invoiceImage => '发票图片',
    CloudUploadContent.invoiceText => '从发票附件提取或识别出的文字',
  };
}

String _privacyDescription(CloudUploadContent content) {
  return switch (content) {
    CloudUploadContent.orderImage ||
    CloudUploadContent.invoiceImage => '图片可能包含姓名、地址、单号、商家和金额等信息。',
    CloudUploadContent.orderText ||
    CloudUploadContent.invoiceText => '发送内容可能包含单号、商家、日期和金额等信息。',
  };
}
