import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/meal_proof_item.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/data/services/receipt_pdf_image.dart';
import 'package:receipt_tamer/presentation/screens/export/export_attachment_issues.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('receipt_export_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('用餐证明和发票 PDF 共用首帧解码，原图保持不变', () async {
    final source = img.Image(width: 48, height: 96);
    img.fill(source, color: img.ColorRgb8(250, 50, 25));
    final frames = source.clone()..addFrame(img.Image(width: 48, height: 96));
    final inputs = {
      'bmp': img.encodeBmp(source),
      'gif': img.encodeGif(frames),
      // 1×1 lossless WebP.
      'webp': base64Decode('UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA=='),
    };
    final paths = <String>[];
    for (final entry in inputs.entries) {
      final file = File('${tempDir.path}/source.${entry.key}');
      await file.writeAsBytes(entry.value);
      paths.add(file.path);
    }
    final proof = '${tempDir.path}/proof.pdf';
    final bill = '${tempDir.path}/bill.pdf';
    await MealProofExportService.generatePdf(
      items: [
        for (final path in paths) MealProofItem(order: Order(imagePath: path)),
      ],
      outputPath: proof,
      getImagePath: (path) => path,
    );
    await InvoiceExportService.generateInvoicePdf(
      items: [
        for (final path in paths)
          InvoiceExportItem(
            invoice: Invoice(imagePath: path),
            orders: const [],
          ),
      ],
      outputPath: bill,
      getFilePath: (path) => path,
    );
    for (final (path, pages) in [(proof, 1), (bill, 2)]) {
      final document = PdfDocument(inputBytes: await File(path).readAsBytes());
      addTearDown(document.dispose);
      expect(document.pages.count, pages);
    }
    for (final (index, path) in paths.indexed) {
      expect(await File(path).readAsBytes(), inputs.values.elementAt(index));
    }
  });

  test('相机图按 EXIF 方向解码，超长截图在解码时等比缩放', () async {
    final photo = img.Image(width: 96, height: 48);
    photo.exif.imageIfd.orientation = 6;
    final file = File('${tempDir.path}/camera.jpg');
    await file.writeAsBytes(img.encodeJpg(photo));
    final upright = await ReceiptPdfImage.load(file.path);
    expect((upright.width, upright.height), (48, 96));
    final long = File('${tempDir.path}/long.png');
    await long.writeAsBytes(img.encodePng(img.Image(width: 100, height: 5000)));
    final thumbnail = await ReceiptPdfImage.load(long.path);
    expect(thumbnail.height, ReceiptPdfImage.maxSide);
    expect(thumbnail.width, (ReceiptPdfImage.maxSide / 50).round());
    final animated = img.Image(width: 10, height: 5000)
      ..addFrame(img.Image(width: 10, height: 5000));
    final gif = File('${tempDir.path}/animated.gif');
    await gif.writeAsBytes(img.encodeGif(animated));
    final first = await ReceiptPdfImage.load(gif.path);
    expect(first.height, ReceiptPdfImage.maxSide);
    expect(first.width, (ReceiptPdfImage.maxSide / 500).round());
  });

  test('非空损坏图片按材料定位异常记录，整份 PDF 不写出', () async {
    final file = File('${tempDir.path}/broken.heic');
    await file.writeAsBytes([1, 2, 3, 4]);
    final proof = '${tempDir.path}/proof.pdf';
    final bill = '${tempDir.path}/invoice.pdf';
    final missing = throwsA(
      predicate<Object>((error) {
        final issue = ExportAttachmentIssues.from(error);
        return issue != null &&
            issue.title.contains('无法读取') &&
            issue.items.single.id == 8;
      }),
    );
    await expectLater(
      MealProofExportService.generatePdf(
        items: [MealProofItem(order: Order(id: 8, imagePath: file.path))],
        outputPath: proof,
        getImagePath: (path) => path,
      ),
      missing,
    );
    await expectLater(
      InvoiceExportService.generateInvoicePdf(
        items: [
          InvoiceExportItem(
            invoice: Invoice(id: 8, imagePath: file.path),
            orders: const [],
          ),
        ],
        outputPath: bill,
        getFilePath: (path) => path,
      ),
      missing,
    );
    expect(await File(proof).exists(), isFalse);
    expect(await File(bill).exists(), isFalse);
  });

  test('invoice label keeps a 50-character remark and linked order time', () {
    final remark = List.filled(50, '备').join();
    final item = InvoiceExportItem(
      invoice: const Invoice(id: 8, imagePath: 'invoice.png'),
      orders: const [
        Order(
          id: 3,
          imagePath: 'order.png',
          orderDate: '2026-07-16',
          mealTime: 'lunch',
        ),
      ],
      remark: remark,
    );

    expect(item.buildLabel(), startsWith('$remark|'));
    expect(item.buildLabel(), contains('2026年07月16日午餐'));
    expect(item.buildLabel(showRemark: false), '2026年07月16日午餐');
    expect(item.buildLabel(showTimeLabel: false), remark);
  });

  test(
    'invoice attachment validation partitions missing and usable files',
    () async {
      final existingPath =
          '${tempDir.path}${Platform.pathSeparator}invoice.png';
      await File(existingPath).writeAsBytes([1, 2, 3]);
      final existing = InvoiceExportItem(
        invoice: Invoice(id: 1, imagePath: existingPath),
        orders: const [],
      );
      final missing = InvoiceExportItem(
        invoice: Invoice(
          id: 2,
          imagePath: '${tempDir.path}${Platform.pathSeparator}missing.png',
        ),
        orders: const [],
      );
      const empty = InvoiceExportItem(
        invoice: Invoice(id: 3, imagePath: ''),
        orders: [],
      );

      final result = await InvoiceExportService.validateAttachments(
        items: [existing, missing, empty],
        getFilePath: (path) => path,
      );

      expect(result.exportableItems, [existing]);
      expect(result.unavailableItems, [missing, empty]);
    },
  );

  test(
    'missing invoice attachment never creates a blank success PDF',
    () async {
      final outputPath = '${tempDir.path}${Platform.pathSeparator}invoice.pdf';
      final item = InvoiceExportItem(
        invoice: Invoice(
          id: 9,
          imagePath: '${tempDir.path}${Platform.pathSeparator}missing.png',
        ),
        orders: const [],
      );

      await expectLater(
        InvoiceExportService.generateInvoicePdf(
          items: [item],
          outputPath: outputPath,
          getFilePath: (path) => path,
        ),
        throwsA(isA<InvoiceAttachmentUnavailableException>()),
      );
      expect(await File(outputPath).exists(), isFalse);
    },
  );

  test(
    'missing order screenshot never creates a partial meal proof PDF',
    () async {
      final outputPath = '${tempDir.path}${Platform.pathSeparator}meal.pdf';
      final order = Order(
        id: 4,
        imagePath: '${tempDir.path}${Platform.pathSeparator}missing.png',
      );
      final item = MealProofItem(
        order: order,
        invoice: null,
        proratedInvoiceAmount: 0,
        totalInvoiceAmount: 0,
        isProRated: false,
      );

      await expectLater(
        MealProofExportService.generatePdf(
          items: [item],
          outputPath: outputPath,
          getImagePath: (path) => path,
        ),
        throwsA(isA<MealProofAttachmentUnavailableException>()),
      );
      expect(await File(outputPath).exists(), isFalse);
    },
  );

  test(
    'meal proof PDF distinguishes paid amount, allocation and full invoice even at large amounts',
    () async {
      final path = '${tempDir.path}/meal.png';
      final pdf = '${tempDir.path}/proof.pdf';
      await File(
        path,
      ).writeAsBytes(img.encodePng(img.Image(width: 160, height: 90)));
      await MealProofExportService.generatePdf(
        items: [
          for (final split in [true, false])
            MealProofItem(
              order: Order(
                id: split ? 1 : 2,
                amount: 99999999.99,
                imagePath: path,
                orderDate: '2026-07-16',
                mealTime: 'dinner',
              ),
              invoice: const Invoice(totalAmount: 99999999.98),
              proratedInvoiceAmount: split ? 99999999.97 : 99999999.98,
              totalInvoiceAmount: 99999999.98,
              isProRated: split,
            ),
        ],
        outputPath: pdf,
        getImagePath: (path) => path,
      );
      final document = PdfDocument(inputBytes: await File(pdf).readAsBytes());
      final text = PdfTextExtractor(
        document,
      ).extractText().replaceAll(RegExp(r'\s+'), '');
      document.dispose();
      expect(text, contains('实付99999999.99元'));
      expect(text, contains('分摊99999999.97/99999999.98元'));
      expect(text, contains('发票金额99999999.98元'));
    },
  );

  test('generated invoice PDF contains remark and order-time stamps', () async {
    final sourcePath = '${tempDir.path}${Platform.pathSeparator}invoice.png';
    final outputPath = '${tempDir.path}${Platform.pathSeparator}invoice.pdf';
    final sourceImage = img.Image(width: 160, height: 90);
    img.fill(sourceImage, color: img.ColorRgb8(245, 245, 245));
    await File(sourcePath).writeAsBytes(img.encodePng(sourceImage));
    final remark = List.filled(50, 'A').join();
    final item = InvoiceExportItem(
      invoice: Invoice(id: 10, imagePath: sourcePath),
      orders: const [Order(orderDate: '2026-07-16', mealTime: 'dinner')],
      remark: remark,
    );

    await InvoiceExportService.generateInvoicePdf(
      items: [item],
      outputPath: outputPath,
      getFilePath: (path) => path,
      showRemark: true,
      showTimeLabel: true,
    );

    final document = PdfDocument(
      inputBytes: await File(outputPath).readAsBytes(),
    );
    final extracted = PdfTextExtractor(document).extractText();
    document.dispose();
    final normalized = extracted.replaceAll(RegExp(r'\s+'), '');
    expect(normalized, contains(remark));
    expect(normalized, contains('2026年07月16日晚餐'));
  });
}
