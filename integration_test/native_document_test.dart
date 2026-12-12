import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/models/ocr_text_block.dart'
    show OcrRawResultX;
import 'package:receipt_tamer/data/services/ocr_service.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as pdf;

// Exercise the packaged native libraries with a synthetic page. No account,
// network, model download, photo permission or ledger data is needed.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PDFium renders a page that the Android OCR engine can read', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await logService.initialize();
    await pdfrxFlutterInitialize();

    final source = pdf.PdfDocument();
    addTearDown(source.dispose);
    source.pageSettings.orientation = pdf.PdfPageOrientation.landscape;
    source.pageSettings.size = const ui.Size(480, 160);
    source.pageSettings.margins.all = 0;
    source.pages.add().graphics.drawString(
      'TOTAL 123.45',
      pdf.PdfStandardFont(pdf.PdfFontFamily.helvetica, 42),
      bounds: const ui.Rect.fromLTWH(40, 44, 400, 80),
    );
    final bytes = Uint8List.fromList(await source.save());
    final document = await PdfDocument.openData(bytes);
    addTearDown(document.dispose);
    expect(document.pages.single.width, 480);
    final rendered = await document.pages.single.render();
    expect(rendered, isNotNull);
    addTearDown(rendered!.dispose);
    final image = await rendered.createImage();
    addTearDown(image.dispose);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);

    final ocr = OcrService();
    addTearDown(ocr.dispose);
    await ocr.initialize();
    expect(await ocr.waitForInitialization(), isTrue);
    final result = await ocr.recognizeRaw(Uint8List.sublistView(png!));
    expect(result.success, isTrue, reason: result.errorMessage);
    expect(result.fullText, contains('123.45'));
  });
}
