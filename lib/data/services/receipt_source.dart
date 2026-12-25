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

Future<ReceiptSourceIssue?> receiptSourceIssue(
  String path, {
  required bool pdf,
}) async => (await inspectReceiptSource(path, pdf: pdf)).issue;

/// A readable scan can still be transcribed by hand. Retain the structural
/// page count even when a damaged text layer prevents extraction.
Future<({ReceiptSourceIssue? issue, int? pages})> inspectReceiptSource(
  String path, {
  required bool pdf,
}) async {
  try {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      return (issue: ReceiptSourceIssue.missing, pages: null);
    }
    if (pdf) {
      return (issue: null, pages: await PdfService().checkReadable(path));
    }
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
    return (issue: null, pages: null);
  } on PdfReadFailure catch (failure) {
    final issue = switch (failure) {
      PdfReadFailure.missing => ReceiptSourceIssue.missing,
      PdfReadFailure.encrypted => ReceiptSourceIssue.encrypted,
      _ => ReceiptSourceIssue.document,
    };
    return (issue: issue, pages: null);
  } on FileSystemException {
    return (issue: ReceiptSourceIssue.missing, pages: null);
  } catch (_) {
    final issue = pdf ? ReceiptSourceIssue.document : ReceiptSourceIssue.image;
    return (issue: issue, pages: null);
  }
}
