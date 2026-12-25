import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/models/ocr_text_block.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/data/services/llm_prompt_service.dart';
import 'package:receipt_tamer/data/services/ocr_service.dart';
import 'package:receipt_tamer/data/services/pdf_service.dart';
import 'package:receipt_tamer/data/services/receipt_source.dart';

import 'assistant_attachment.dart';
import 'intake.dart';
import 'intake_duplicates.dart';
import 'intake_parser.dart';

enum IntakeModel { local, cloudText, cloudImage }

/// All automatic work is local. The only outbound operation is [suggest],
/// scoped to a single attachment, approved connection and payload type.
class IntakeReader {
  IntakeReader({
    OcrService? ocr,
    PdfService? pdfService,
    LlmConfigService? config,
    OrderRepository? orders,
    InvoiceRepository? invoices,
  }) : _ocr = ocr ?? OcrService(),
       _pdf = pdfService ?? PdfService(),
       _config = config ?? LlmConfigService(),
       _orders = orders ?? OrderRepository(),
       _invoices = invoices ?? InvoiceRepository();

  final OcrService _ocr;
  final PdfService _pdf;
  final LlmConfigService _config;
  final OrderRepository _orders;
  final InvoiceRepository _invoices;
  static const _parser = IntakeParser();
  static const _reviewPdf = '多页 PDF 需要拆分或核对，请走手工录入';

  Future<IntakeDraft> read(AssistantAttachment file) async {
    var hash = '';
    try {
      if (!file.supported) throw const FormatException();
      hash = await intakeDigest(file.path);
      if (hash.isEmpty) throw const FormatException();
      var source = '本机 OCR';
      var multiPage = false;
      String text;
      if (file.isPdf) {
        final content = await _pdf.read(file.path);
        multiPage = content.pages > 1;
        text = content.text;
        source = 'PDF 原文';
        if ('\f'.allMatches(text).length + 1 != content.pages) {
          throw const FormatException();
        }
        if (text.trim().isEmpty && !multiPage) {
          text = await _scan(await _pdf.renderSinglePage(file.path));
          source = 'PDF 本机 OCR';
        }
      } else {
        text = await _scan(await File(file.path).readAsBytes());
      }
      if (text.trim().isEmpty) throw const FormatException();
      return _parser.parse(
        path: file.path,
        hash: hash,
        text: text,
        pdf: file.isPdf,
        multiPage: multiPage,
        source: source,
      );
    } catch (error) {
      final (:issue, :pages) = switch (error) {
        _ when hash.isEmpty => (issue: ReceiptSourceIssue.missing, pages: null),
        PdfReadFailure.encrypted => (
          issue: ReceiptSourceIssue.encrypted,
          pages: null,
        ),
        _ => await inspectReceiptSource(file.path, pdf: file.isPdf),
      };
      final multiple = file.isPdf && issue == null && pages != 1;
      return IntakeDraft(
        path: file.path,
        hash: hash,
        isInvoice: file.isPdf,
        multiple: multiple,
        requiresReview: true,
        originalReadable: issue == null,
        error:
            issue?.message ??
            (multiple
                ? _reviewPdf
                : error is PdfReadFailure && error != PdfReadFailure.unreadable
                ? error.message
                : '未能提取文字，可重试或手工核对'),
      );
    }
  }

  Future<String> _scan(Uint8List bytes) async {
    await _ocr.initialize();
    if (!await _ocr.waitForInitialization()) return '';
    final result = await _ocr.recognizeRaw(bytes);
    return result.success ? result.sortedText : '';
  }

  Future<List<IntakeDraft>> check(
    List<IntakeDraft> drafts, {
    bool Function()? stopped,
  }) async {
    if (!drafts.any((draft) => draft.hash.isNotEmpty)) return drafts;
    // Older hand-edited drafts could have lost the original read error.
    final verified = <IntakeDraft>[];
    for (final draft in drafts) {
      if (stopped?.call() == true) return const [];
      verified.add(await verifyOriginal(draft));
    }
    return IntakeDuplicates().check(
      verified,
      orders: await _orders.getAll(),
      invoices: await _invoices.getAll(),
      stopped: stopped,
    );
  }

  Future<IntakeDraft> verifyOriginal(IntakeDraft draft) async {
    if (draft.originalReadable == false ||
        draft.originalReadable == true && !draft.isPdf ||
        draft.hash.isEmpty ||
        draft.evidence.isNotEmpty) {
      return draft;
    }
    // A previous version treated readable PDFs with failed extraction as a
    // single page. Hand edits can have cleared the original error already.
    final (:issue, :pages) = await inspectReceiptSource(
      draft.path,
      pdf: draft.isPdf,
    );
    final multiple =
        draft.multiple || draft.isPdf && issue == null && pages != 1;
    return draft.copyWith(
      originalReadable: issue == null,
      multiple: multiple,
      error:
          issue?.message ??
          (multiple && draft.isPdf ? _reviewPdf : draft.error),
      requiresReview: multiple || issue != null || draft.requiresReview,
    );
  }

  Future<LlmBackendConfig> config() => _config.load();

  Future<ModelProviderConfig> cloudProvider(LlmBackendConfig config) async {
    final account = await _config.adapter.account();
    if (!account.connected ||
        account.connectionId != config.connectionId ||
        account.provider.endpoint != config.cloud.endpoint ||
        account.provider.model != config.cloud.modelName) {
      throw const DeepSeekException('模型供应商已更改，请重新确认。');
    }
    return account.provider;
  }

  Future<IntakeDraft> suggest(
    IntakeDraft draft, {
    required IntakeModel model,
    required bool consented,
    String? connectionId,
    ModelProviderConfig? approvedProvider,
    Future<void>? cancelSignal,
  }) async {
    if (!consented || !draft.canCorrect) {
      throw StateError('未授权');
    }
    final image = model == IntakeModel.cloudImage;
    if (image && (draft.isPdf || !AssistantAttachment(draft.path).supported) ||
        !image && draft.evidence.trim().isEmpty) {
      throw const FormatException('缺少授权内容');
    }
    final current = await config();
    final type = draft.isInvoice ? OcrType.invoice : OcrType.order;
    if (model == IntakeModel.local) {
      if (current.backendType != LlmBackendType.localMnn) {
        throw StateError('本机模型已停用');
      }
      final result = await _ocr.llmService!.extractLocalOnly(
        draft.evidence,
        type,
      );
      return _parser.merge(draft, result, '本机 MNN');
    }
    if (approvedProvider != null &&
        (connectionId != current.connectionId ||
            approvedProvider.endpoint != current.cloud.endpoint ||
            approvedProvider.model != current.cloud.modelName)) {
      throw const DeepSeekException('模型供应商已更改，请重新确认。');
    }
    if (current.backendType != LlmBackendType.openAiCompatible ||
        connectionId == null ||
        connectionId != current.connectionId ||
        image && !current.cloud.isMultimodal) {
      throw StateError('识别配置已改变');
    }
    final LlmRequest request;
    if (image) {
      final bytes = await File(draft.path).readAsBytes();
      if (sha256.convert(bytes).toString() != draft.hash) {
        throw StateError('原件已变更');
      }
      // Only send image data, even if a non-image was renamed by the picker.
      final mime = switch (bytes) {
        [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...] => 'image/png',
        [0xff, 0xd8, 0xff, ...] => 'image/jpeg',
        [0x52, 0x49, 0x46, 0x46, _, _, _, _, 0x57, 0x45, 0x42, 0x50, ...] =>
          'image/webp',
        _ => throw const FormatException('不支持该图片'),
      };
      request = LlmRequest(
        LlmPromptBuilder.buildImagePrompt(type),
        imageBytes: bytes,
        mimeType: mime,
      );
    } else {
      request = LlmRequest(
        LlmPromptBuilder.buildTextPrompt(type, draft.evidence),
      );
    }
    final response = await _config.adapter.recognizeOnce(
      connectionId: connectionId,
      request: request,
      consented: consented,
      cancelSignal: cancelSignal,
    );
    return _parser.merge(
      draft,
      LlmResultParser.parse(response, type),
      '${approvedProvider?.modelLabel ?? current.cloud.modelName} ${image ? '原图' : '文字'}',
    );
  }
}
