import 'dart:typed_data';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/data/services/receipt_source.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/models/ocr_text_block.dart';
import 'package:receipt_tamer/data/services/llm_service.dart';
import 'package:receipt_tamer/data/services/ocr_service.dart';
import 'package:receipt_tamer/data/services/pdf_service.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File file;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('receipt_pdf_read_');
    file = File('${root.path}/receipt.pdf');
  });
  tearDown(() => root.delete(recursive: true));
  void writePdf({String? text, int pages = 1, bool encrypted = false}) {
    final document = PdfDocument();
    try {
      if (encrypted) document.security.userPassword = 'protected';
      for (var page = 0; page < pages; page++) {
        final graphics = document.pages.add().graphics;
        if (text != null) {
          graphics.drawString(
            text,
            PdfStandardFont(PdfFontFamily.helvetica, 14),
            bounds: const Rect.fromLTWH(20, 20, 350, 35),
          );
        }
      }
      file.writeAsBytesSync(document.saveSync());
    } finally {
      document.dispose();
    }
  }

  test('缺失、损坏、加密文件给出不同原因，助手保留手工入口', () async {
    final service = PdfService();
    await expectLater(service.read(file.path), throwsA(PdfReadFailure.missing));
    expect(
      await receiptSourceIssue(file.path, pdf: true),
      ReceiptSourceIssue.missing,
    );
    file.writeAsStringSync('not a PDF');
    await expectLater(
      service.read(file.path),
      throwsA(PdfReadFailure.unreadable),
    );
    writePdf(text: 'invoice', encrypted: true);
    await expectLater(
      service.read(file.path),
      throwsA(PdfReadFailure.encrypted),
    );
    final draft = await IntakeReader().read(AssistantAttachment(file.path));
    expect(draft.error, PdfReadFailure.encrypted.message);
    expect(
      await receiptSourceIssue(file.path, pdf: true),
      ReceiptSourceIssue.encrypted,
    );
    expect(draft.canCorrect, isFalse);
    expect(draft.originalReadable, isFalse);
    final older = draft.copyWith(
      checked: true,
      requiresReview: false,
      error: null,
      amountCents: 1280,
      date: DateTime(2026, 12, 17),
      source: '手工核对',
    );
    expect(older.canSave, isFalse);
    final json = older.toJson()..remove('originalReadable');
    final rechecked = await IntakeReader().verifyOriginal(
      IntakeDraft.fromJson(json),
    );
    expect(rechecked.error, PdfReadFailure.encrypted.message);
    expect(rechecked.amountCents, 1280);
    expect(rechecked.canSave, isFalse);
    expect(IntakeDraft.fromJson(rechecked.toJson()).canCorrect, isFalse);
    expect(draft.requiresReview, isTrue);
  });

  test('文字层损坏时按 PDF 结构区分单页和多页，并复核旧草稿', () async {
    final reader = IntakeReader(pdfService: _BrokenTextLayer());
    writePdf(text: 'Receipt', pages: 2);
    final draft = await reader.read(AssistantAttachment(file.path));
    expect(draft.originalReadable, isTrue);
    expect(draft.multiple, isTrue);
    expect(draft.requiresReview, isTrue);
    expect(draft.canCorrect, isFalse);
    expect(draft.error, contains('多页'));
    final old = draft.copyWith(
      multiple: false,
      requiresReview: false,
      error: null,
    );
    final rechecked = await reader.verifyOriginal(old);
    expect(rechecked.multiple, isTrue);
    expect(rechecked.requiresReview, isTrue);
    expect(rechecked.canCorrect, isFalse);

    writePdf(text: 'Receipt');
    final single = await reader.read(AssistantAttachment(file.path));
    expect(single.originalReadable, isTrue);
    expect(single.multiple, isFalse);
    expect(single.canCorrect, isTrue);
  });

  test('单页扫描件可手工补录，损坏的原图不能只补金额后入库', () async {
    writePdf();
    final draft = await IntakeReader(
      pdfService: _Scanner(),
      ocr: _TextOnlyOcr(),
    ).read(AssistantAttachment(file.path));
    expect(draft.error, contains('提取文字'));
    expect(draft.originalReadable, isTrue);
    expect(draft.canCorrect, isTrue);
    file.writeAsStringSync('not a valid document');
    expect(
      await receiptSourceIssue(file.path, pdf: true),
      ReceiptSourceIssue.document,
    );
    expect(
      await receiptSourceIssue(file.path, pdf: false),
      ReceiptSourceIssue.image,
    );
  });

  test('不足 20 字的原文不需要图片识别，预读结果可直接交给所选文字模型', () async {
    writePdf(text: 'CNY 21.30');
    final source = await PdfService().read(file.path);
    expect(source.pages, 1);
    expect(source.text, 'CNY 21.30');
    final service = _TextOnlyOcr();
    final container = ProviderContainer(
      overrides: [ocrServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    const config = LlmBackendConfig(backendType: LlmBackendType.localMnn);
    final result = await container
        .read(ocrProvider.notifier)
        .recognizeInvoiceFromPdf(
          file.path,
          approvedConfig: config,
          prepared: source,
        );
    expect(result?.success, isTrue);
    expect(service.llmService.text, source.text);
    expect(service.llmService.approved, same(config));
    expect(container.read(ocrProvider).isLoading, isFalse);
    expect(service.initializations, 0);
  });

  test('单页扫描件先在本机识字，即使支持多模态也只提交文字', () async {
    writePdf();
    final service = _ScanOcr();
    final container = ProviderContainer(
      overrides: [
        ocrServiceProvider.overrideWithValue(service),
        pdfServiceProvider.overrideWithValue(_Scanner()),
      ],
    );
    addTearDown(container.dispose);
    const config = LlmBackendConfig(
      backendType: LlmBackendType.openAiCompatible,
      connectionId: 'test',
      cloud: OpenAiCompatibleConfig(
        isMultimodal: true,
        modelName: 'model',
        endpoint: 'https://example.com',
      ),
    );
    final result = await container
        .read(ocrProvider.notifier)
        .recognizeInvoiceFromPdf(file.path, approvedConfig: config);
    expect(result?.success, isTrue);
    expect(service.llmService.text, 'printed value');
    expect(service.llmService.approved, same(config));
    expect(container.read(ocrProvider).isLoading, isFalse);
  });

  test('多页原文保留分页边界，供逐页核对发票号码', () async {
    writePdf(text: 'Receipt 1234', pages: 2);
    final source = await PdfService().read(file.path);
    expect(source.text.split('\f'), ['Receipt 1234', 'Receipt 1234']);
  });

  test('多页无文字文件保留核对标志，不会把第一页当作整张发票', () async {
    writePdf(pages: 2);
    final source = await PdfService().read(file.path);
    expect(source.pages, 2);
    expect(source.text, isEmpty);
    final draft = await IntakeReader().read(AssistantAttachment(file.path));
    expect(draft.multiple, isTrue);
    expect(draft.requiresReview, isTrue);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final result = await container
        .read(ocrProvider.notifier)
        .recognizeInvoiceFromPdf(file.path);
    expect(result?.errorMessage, PdfReadFailure.multipleScans.message);
    expect(container.read(ocrProvider).isLoading, isFalse);
  });
}

class _TextOnlyOcr extends OcrService {
  @override
  final _TextModel llmService = _TextModel();
  int initializations = 0;

  @override
  Future<bool> waitForInitialization() async => false;
  @override
  Future<bool> initialize() async {
    initializations++;
    return false;
  }
}

class _TextModel extends LlmService {
  String? text;
  LlmBackendConfig? approved;
  @override
  Future<OcrResult> extractStructuredDataFromText(
    String input,
    OcrType type, {
    LlmBackendConfig? approvedConfig,
  }) async {
    text = input;
    approved = approvedConfig;
    return OcrResult.invoiceSuccess(
      invoiceNumber: '1',
      invoiceDate: '2026-12-19',
      totalAmount: 21.30,
    );
  }
}

class _BrokenTextLayer extends PdfService {
  @override
  Future<ReceiptPdfContent> read(String path) async =>
      throw PdfReadFailure.unreadable;
}

class _Scanner extends PdfService {
  @override
  Future<Uint8List> renderSinglePage(String path) async =>
      Uint8List.fromList([10, 20]);
}

class _ScanOcr extends _TextOnlyOcr {
  @override
  Future<bool> waitForInitialization() async => true;

  @override
  Future<OcrRawResult> recognizeRaw(Uint8List imageBytes) async {
    expect(imageBytes, [10, 20]);
    return OcrRawResultFactory.success(
      textBlocks: const [
        OcrTextBlock(text: 'printed value', boundingBox: [], confidence: 1),
      ],
    );
  }
}
