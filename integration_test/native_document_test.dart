import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/meal_proof_item.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/models/ocr_text_block.dart'
    show OcrRawResultX;
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/invoice_page_plan.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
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

  testWidgets('动态图导出首帧，证明保留方向，发票旋转后可见且不影响下一张', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await logService.initialize();
    await pdfrxFlutterInitialize();
    final dir = await Directory.systemTemp.createTemp('receipt_bitmap_');
    addTearDown(() => dir.delete(recursive: true));
    final red = img.ColorRgb8(255, 0, 0);
    final blue = img.ColorRgb8(0, 0, 255);
    final green = img.ColorRgb8(0, 255, 0);
    final source = img.Image(width: 60, height: 120);
    for (final pixel in source) {
      pixel.set(pixel.y < 60 ? red : blue);
    }
    source.addFrame(img.fill(img.Image(width: 60, height: 120), color: green));
    final gif = await File(
      '${dir.path}/receipt.gif',
    ).writeAsBytes(img.encodeGif(source));
    final bmp = await File('${dir.path}/receipt.bmp').writeAsBytes(
      img.encodeBmp(img.fill(img.Image(width: 120, height: 60), color: green)),
    );
    final proof = '${dir.path}/proof.pdf';
    final bill = '${dir.path}/invoice.pdf';
    await MealProofExportService.generatePdf(
      items: [MealProofItem(order: Order(imagePath: gif.path))],
      outputPath: proof,
      getImagePath: (path) => path,
    );
    await InvoiceExportService.generateInvoicePdf(
      items: [
        for (final file in [gif, bmp])
          InvoiceExportItem(
            invoice: Invoice(imagePath: file.path),
            orders: const [],
          ),
      ],
      outputPath: bill,
      getFilePath: (path) => path,
    );
    for (final path in [proof, bill]) {
      final document = await PdfDocument.openFile(path);
      addTearDown(document.dispose);
      final page = (await document.pages.single.render())!;
      addTearDown(page.dispose);
      final image = await page.createImage();
      addTearDown(image.dispose);
      final pixels = (await image.toByteData())!;
      List<int> sample(double x, double y) {
        final offset =
            4 *
            ((image.height * y).floor() * image.width +
                (image.width * x).floor());
        return [
          for (var k = 0; k < 3; k++) pixels.getUint8(offset + k) > 160 ? 1 : 0,
        ];
      }

      if (path == proof) {
        expect(sample(.28, .19), [1, 0, 0]);
        expect(sample(.28, .39), [0, 0, 1]);
      } else {
        expect(sample(.25, .25), [0, 0, 1]);
        expect(sample(.75, .25), [1, 0, 0]);
        expect(sample(.50, .75), [0, 1, 0]);
      }
    }
  });

  testWidgets('多页发票按确认范围和原顺序双联排版，备注仅出现一次', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await logService.initialize();
    await pdfrxFlutterInitialize();
    final dir = await Directory.systemTemp.createTemp('invoice_pages_');
    addTearDown(() => dir.delete(recursive: true));

    final file = File('${dir.path}/source.PDF');
    final source = pdf.PdfDocument();
    addTearDown(source.dispose);
    source.pageSettings.orientation = pdf.PdfPageOrientation.landscape;
    source.pageSettings.size = const ui.Size(240, 120);
    source.pageSettings.margins.all = 0;
    for (final color in [
      pdf.PdfColor(255, 0, 0),
      pdf.PdfColor(0, 255, 0),
      pdf.PdfColor(0, 0, 255),
    ]) {
      source.pages.add().graphics.drawRectangle(
        bounds: const ui.Rect.fromLTWH(0, 0, 240, 120),
        brush: pdf.PdfSolidBrush(color),
      );
    }
    await file.writeAsBytes(await source.save());
    final invoice = Invoice(id: 7, imagePath: file.path);
    final sources = await InvoicePagePlan.inspect([invoice]);
    expect(sources.single.pages, 3);
    const remark = 'REF-72';

    Future<void> export(String path, InvoicePagePlan plan) =>
        InvoiceExportService.generateInvoicePdf(
          items: [
            InvoiceExportItem(
              invoice: invoice,
              orders: const [],
              remark: remark,
            ),
          ],
          outputPath: path,
          getFilePath: (path) => path,
          pagePlan: plan,
        );

    for (final mode in InvoicePageMode.values) {
      final path = '${dir.path}/${mode.name}.pdf';
      await export(path, InvoicePagePlan.selected(sources, mode));
      final bytes = await File(path).readAsBytes();
      final output = pdf.PdfDocument(inputBytes: bytes);
      final text = pdf.PdfTextExtractor(
        output,
      ).extractText().replaceAll(RegExp(r'\s+'), '');
      output.dispose();
      expect(remark.allMatches(text), hasLength(1));

      final rendered = await PdfDocument.openData(bytes);
      try {
        final all = mode == InvoicePageMode.all;
        expect(rendered.pages, hasLength(all ? 2 : 1));
        for (final (index, page) in rendered.pages.indexed) {
          final raster = (await page.render())!;
          final image = await raster.createImage();
          try {
            final pixels = (await image.toByteData())!;
            List<int> sample(int quarter) {
              final offset =
                  (image.width * (image.height * quarter ~/ 4) +
                      image.width ~/ 2) *
                  4;
              return [
                for (var n = 0; n < 3; n++)
                  pixels.getUint8(offset + n) > 160 ? 1 : 0,
              ];
            }

            expect(sample(1), index == 0 ? [1, 0, 0] : [0, 0, 1]);
            expect(sample(3), all && index == 0 ? [0, 1, 0] : [1, 1, 1]);
          } finally {
            image.dispose();
            raster.dispose();
          }
        }
      } finally {
        await rendered.dispose();
      }
    }
    final stale = '${dir.path}/stale.pdf';
    await expectLater(
      export(stale, const InvoicePagePlan.single()),
      throwsA(isA<LedgerChanged>()),
    );
    expect(await File(stale).exists(), isFalse);
  });
}
