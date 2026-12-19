import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/data/services/pdf_service.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';
import 'package:receipt_tamer/presentation/utils/ai_use_disclosure.dart';

import 'app_notice.dart';
import 'receipt_editor.dart';

/// Never ask for a provider or an upload before checking the local attachment.
/// The caller rechecks the original when applying the result.
Future<OcrResult?> recognizeReceipt(
  BuildContext context,
  WidgetRef ref, {
  required String path,
  required OcrType type,
  required FocusNode manualFocus,
  required bool Function() current,
  bool isPdf = false,
}) async {
  bool active() =>
      context.mounted && current() && ModalRoute.of(context)?.isCurrent == true;
  FocusManager.instance.primaryFocus?.unfocus();
  try {
    ReceiptPdfContent? prepared;
    if (isPdf) {
      prepared = await ref.read(pdfServiceProvider).read(path);
      if (prepared.pages > 1 && prepared.text.isEmpty) {
        throw PdfReadFailure.multipleScans;
      }
    } else {
      final file = await File(path).stat();
      if (file.type != FileSystemEntityType.file || file.size == 0) {
        if (context.mounted && active()) {
          AppNotice.error(context, '图片不存在或为空，请重新选择');
        }
        return null;
      }
    }
    if (!active()) return null;
    final settings = LlmConfigService();
    var config = await settings.load();
    if (!context.mounted || !active()) return null;
    if (config.backendType == LlmBackendType.unset) {
      final choice = await showAiAnalysisChoiceDialog(context);
      if (!context.mounted || !active() || choice == null) return null;
      if (choice == AiAnalysisChoice.manual) {
        manualFocus.requestFocus();
        return null;
      }
      await context.push(
        choice == AiAnalysisChoice.cloud
            ? '/settings/model-management?section=provider'
            : '/settings/model-management',
      );
      if (!active()) return null;
      config = await settings.load();
      if (!context.mounted || !active() || !config.isConfigured) return null;
      if ((config.backendType == LlmBackendType.openAiCompatible) !=
          (choice == AiAnalysisChoice.cloud)) {
        AppNotice.info(context, '识别方式已更改，请重新点按识别');
        return null;
      }
    }

    final image = !isPdf && config.cloud.isMultimodal;
    final content = type == OcrType.order
        ? image
              ? CloudUploadContent.orderImage
              : CloudUploadContent.orderText
        : image
        ? CloudUploadContent.invoiceImage
        : CloudUploadContent.invoiceText;
    final allowed = await confirmCloudUploadIfNeeded(
      context,
      config: config,
      content: content,
    );
    if (!context.mounted || !active() || !allowed) return null;

    final result = await showDialog<OcrResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RecognitionDialog(
        path: path,
        type: type,
        config: config,
        pdf: prepared,
      ),
    );
    if (!context.mounted || !active() || result == null) return null;
    if (!result.success) {
      AppNotice.error(context, result.errorMessage ?? '识别失败，请重试或手动填写');
      return null;
    }
    return result;
  } on PdfReadFailure catch (error) {
    if (context.mounted && active()) AppNotice.error(context, error.message);
  } catch (error) {
    logService.e(
      LogConfig.moduleUi,
      '单据识别准备失败',
      error.runtimeType,
      StackTrace.current,
    );
    if (context.mounted && active()) {
      AppNotice.error(context, '无法开始识别，请重试或手动填写');
    }
  }
  return null;
}

class _RecognitionDialog extends ConsumerStatefulWidget {
  const _RecognitionDialog({
    required this.path,
    required this.type,
    required this.config,
    this.pdf,
  });
  final String path;
  final OcrType type;
  final LlmBackendConfig config;
  final ReceiptPdfContent? pdf;

  @override
  ConsumerState<_RecognitionDialog> createState() => _RecognitionDialogState();
}

class _RecognitionDialogState extends ConsumerState<_RecognitionDialog> {
  bool _cancelled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted) return;
    if (_cancelled) {
      Navigator.pop(context);
      return;
    }
    final recognizer = ref.read(ocrProvider.notifier);
    final path = widget.path;
    final config = widget.config;
    OcrResult? result;
    try {
      if (widget.pdf != null) {
        result = await recognizer.recognizeInvoiceFromPdf(
          path,
          approvedConfig: config,
          prepared: widget.pdf,
        );
      } else if (widget.type == OcrType.invoice) {
        result = await recognizer.recognizeInvoiceWithProgress(
          path,
          approvedConfig: config,
        );
      } else {
        result = await recognizer.recognizeOrderWithProgress(
          path,
          approvedConfig: config,
        );
      }
    } catch (error) {
      logService.e(
        LogConfig.moduleUi,
        '单据识别失败',
        error.runtimeType,
        StackTrace.current,
      );
      if (mounted && !_cancelled) {
        recognizer.cancelRecognition();
        result = OcrResult.failure(
          errorMessage: '识别失败，请重试或手动填写',
          type: widget.type,
        );
      }
    }
    if (mounted) Navigator.pop(context, _cancelled ? null : result);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: ReceiptRecognitionStatus(
      ocr: ref.watch(ocrProvider),
      cancelled: _cancelled,
      cloud: widget.config.backendType == LlmBackendType.openAiCompatible,
      onCancel: () {
        if (_cancelled) return;
        setState(() => _cancelled = true);
        ref.read(ocrProvider.notifier).cancelRecognition();
      },
    ),
  );
}
