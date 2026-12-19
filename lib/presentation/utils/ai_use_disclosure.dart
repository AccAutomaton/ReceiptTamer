import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';

import '../../data/models/llm_backend.dart';
import '../../data/services/ai_use_disclosure_service.dart';
import '../widgets/common/app_notice.dart';
import '../widgets/common/glass_alert_dialog.dart';

enum AiAnalysisChoice { manual, local, cloud }

enum CloudUploadContent { orderImage, orderText, invoiceImage, invoiceText }

Future<AiAnalysisChoice?> showAiAnalysisChoiceDialog(BuildContext context) {
  return showDialog<AiAnalysisChoice>(
    context: context,
    builder: (dialogContext) => GlassAlertDialog(
      title: const Text('选择录入方式'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _AiChoiceTile(
            icon: Icons.edit_note,
            title: '纯手工',
            description: '直接填写，不调用模型',
            onTap: () => Navigator.pop(dialogContext, AiAnalysisChoice.manual),
          ),
          _AiChoiceTile(
            icon: Icons.phone_android,
            title: '本地模型',
            description: '全程在本机处理',
            onTap: () => Navigator.pop(dialogContext, AiAnalysisChoice.local),
          ),
          _AiChoiceTile(
            icon: Icons.cloud_outlined,
            title: '云端模型',
            description: '经确认后上传，可能产生服务商费用',
            onTap: () => Navigator.pop(dialogContext, AiAnalysisChoice.cloud),
          ),
        ],
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('返回'),
        ),
      ],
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
    AppNotice.warning(context, '请在模型管理中重新确认供应商和上传设置。');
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
        '确认后，当前连接可继续识别订单和发票的${image ? "图片" : "文字"}。可在模型管理中撤销授权。',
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

class _AiChoiceTile extends StatelessWidget {
  const _AiChoiceTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HyperPreference(
      contentPadding: EdgeInsets.zero,
      leading: HyperIcon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title),
      detail: Text(description),
      trailing: const HyperIcon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
