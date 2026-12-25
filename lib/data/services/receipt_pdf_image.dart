import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Match the app's preview decoder, including EXIF orientation and the
/// platform's optional formats. Only the first frame belongs in a PDF.
abstract final class ReceiptPdfImage {
  // The longest printed side is at most one A4 page width at 300 dpi.
  static const maxSide = 2480;

  static Future<PdfBitmap> load(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? frame;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0) throw const FormatException('图片尺寸无效');
      final scale = math.min(1.0, maxSide / math.max(width, height));
      final targetWidth = math.max(1, (width * scale).round());
      final targetHeight = math.max(1, (height * scale).round());
      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      frame = (await codec.getNextFrame()).image;
      // Multi-frame codecs can ignore targetWidth and targetHeight.
      if (frame.width > maxSide || frame.height > maxSide) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawImageRect(
          frame,
          ui.Rect.fromLTWH(
            0,
            0,
            frame.width.toDouble(),
            frame.height.toDouble(),
          ),
          ui.Rect.fromLTWH(
            0,
            0,
            targetWidth.toDouble(),
            targetHeight.toDouble(),
          ),
          ui.Paint()..filterQuality = ui.FilterQuality.high,
        );
        final picture = recorder.endRecording();
        try {
          final scaled = await picture.toImage(targetWidth, targetHeight);
          frame.dispose();
          frame = scaled;
        } finally {
          picture.dispose();
        }
      }
      final png = await frame.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw const FormatException('无法转换图片');
      return PdfBitmap(Uint8List.sublistView(png));
    } finally {
      frame?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// Rotate the PDF drawing coordinates instead of decoding the PNG again.
  static void draw(
    PdfGraphics graphics,
    PdfBitmap image,
    ui.Rect area, {
    bool landscape = false,
  }) {
    if (image.width <= 0 || image.height <= 0 || area.isEmpty) {
      throw const FormatException('图片绘制尺寸无效');
    }
    final turn = landscape && image.height > image.width;
    final width = turn ? image.height : image.width;
    final height = turn ? image.width : image.height;
    final scale = math.min(area.width / width, area.height / height);
    final target = ui.Rect.fromCenter(
      center: area.center,
      width: width * scale,
      height: height * scale,
    );
    if (!turn) {
      graphics.drawImage(image, target);
      return;
    }
    final state = graphics.save();
    try {
      graphics
        ..translateTransform(target.right, target.top)
        ..rotateTransform(90)
        ..drawImage(image, ui.Rect.fromLTWH(0, 0, target.height, target.width));
    } finally {
      graphics.restore(state);
    }
  }
}
