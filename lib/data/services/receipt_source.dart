import 'dart:io';
import 'dart:ui' as ui;

import 'pdf_service.dart';

enum ReceiptSourceIssue {
  missing,
  encrypted,
  document,
  image;

  String get message => switch (this) {
    missing => '文件不可用，请重新选择',
    encrypted => PdfReadFailure.encrypted.message,
    document => PdfReadFailure.unreadable.message,
    image => '无法读取图片，请检查文件或重新选择',
  };
}

/// Check the source separately from text recognition. A readable scan can
/// still be transcribed by hand when OCR fails or finds no text.
Future<ReceiptSourceIssue?> receiptSourceIssue(
  String path, {
  required bool pdf,
}) async {
  try {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      return ReceiptSourceIssue.missing;
    }
    if (pdf) {
      await PdfService().checkReadable(path);
    } else {
      final codec = await ui.instantiateImageCodec(
        await file.readAsBytes(),
        targetWidth: 16,
        targetHeight: 16,
        allowUpscaling: false,
      );
      try {
        (await codec.getNextFrame()).image.dispose();
      } finally {
        codec.dispose();
      }
    }
    return null;
  } on PdfReadFailure catch (failure) {
    return switch (failure) {
      PdfReadFailure.missing => ReceiptSourceIssue.missing,
      PdfReadFailure.encrypted => ReceiptSourceIssue.encrypted,
      _ => ReceiptSourceIssue.document,
    };
  } on FileSystemException {
    return ReceiptSourceIssue.missing;
  } catch (_) {
    return pdf ? ReceiptSourceIssue.document : ReceiptSourceIssue.image;
  }
}
