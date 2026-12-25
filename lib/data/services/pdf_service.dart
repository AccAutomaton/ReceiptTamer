import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat;

import 'package:pdfrx/pdfrx.dart' as pdf;
import 'package:syncfusion_flutter_pdf/pdf.dart';

enum PdfReadFailure implements Exception {
  missing('PDF 文件不存在，请重新选择'),
  encrypted('PDF 已加密，请选择未加密的文件'),
  unreadable('无法读取 PDF，请检查文件或重新选择'),
  multipleScans('多页扫描件请拆分后识别，或手动填写'),
  render('无法读取扫描页，请上传图片或手动填写');

  const PdfReadFailure(this.message);
  final String message;
}

typedef ReceiptPdfContent = ({String path, int pages, String text});

/// Receipt recognition only. Extract text and page count in one pass, off
/// the UI isolate. A page image stays local and never enters a cloud request.
class PdfService {
  Future<ReceiptPdfContent> read(String path) => Isolate.run(() => _read(path));

  /// Validate the pages even when a damaged text layer prevents extraction.
  Future<int> checkReadable(String path) =>
      Isolate.run(() => _read(path, extract: false).pages);

  static ReceiptPdfContent _read(String path, {bool extract = true}) {
    final file = File(path);
    if (!file.existsSync()) throw PdfReadFailure.missing;
    PdfDocument? document;
    try {
      document = PdfDocument(inputBytes: file.readAsBytesSync());
      final pages = document.pages.count;
      if (pages < 1) throw PdfReadFailure.unreadable;
      var text = '';
      if (extract) {
        // Preserve empty pages and boundaries so the assistant can verify
        // that every page belongs to the same invoice.
        final reader = PdfTextExtractor(document);
        final parts = [
          for (var i = 0; i < pages; i++)
            reader
                .extractText(startPageIndex: i, endPageIndex: i)
                .replaceAll('\f', '\n')
                .trim(),
        ];
        if (parts.any((page) => page.isNotEmpty)) text = parts.join('\f');
      }
      return (path: path, pages: pages, text: text);
    } on ArgumentError catch (error) {
      // Syncfusion reports protected files through ArgumentError.
      final reason = error.message.toString().toLowerCase();
      if (reason.contains('password') || reason.contains('encrypted')) {
        throw PdfReadFailure.encrypted;
      }
      throw PdfReadFailure.unreadable;
    } on PdfReadFailure {
      rethrow;
    } catch (_) {
      throw PdfReadFailure.unreadable;
    } finally {
      document?.dispose();
    }
  }

  Future<Uint8List> renderSinglePage(String path) async {
    try {
      await pdf.pdfrxFlutterInitialize();
      final doc = await pdf.PdfDocument.openFile(path);
      try {
        final page = doc.pages.single;
        final scale = min(3.0, 2048 / max(page.width, page.height));
        final rendered = await page.render(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
        );
        if (rendered == null) throw PdfReadFailure.render;
        try {
          final image = await rendered.createImage();
          try {
            final png = await image.toByteData(format: ImageByteFormat.png);
            if (png == null) throw PdfReadFailure.render;
            return Uint8List.sublistView(png);
          } finally {
            image.dispose();
          }
        } finally {
          rendered.dispose();
        }
      } finally {
        await doc.dispose();
      }
    } on PdfReadFailure {
      rethrow;
    } catch (_) {
      throw PdfReadFailure.render;
    }
  }
}
