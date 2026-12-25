import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:path/path.dart' as p;

/// A single request's image parts. These never enter AgentState, storage or
/// textual tool output. An agent can ask for another file on its next step.
class RequestImages {
  static const maxCount = 4;
  static const _maxBytes = 8 * 1024 * 1024;
  static const _full = '本次图片较多，请下一步单独读取这张图片';
  final _parts = <String, core.ImagePart>{};
  int _bytes = 0;

  int get length => _parts.length;

  /// A failure to prepare an image does not invalidate its OCR text.
  Future<String?> add(String id, String path) async {
    if (_parts.containsKey(id)) return null;
    if (length >= maxCount) return _full;
    try {
      final file = File(path);
      final size = await file.length();
      if (_bytes != 0 && _bytes + size > _maxBytes) return _full;
      // Keep the original for OCR, duplicate checks, storage and rollback.
      // Providers receive the first frame as PNG for non-native formats.
      final needsPreview = !const {
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
      }.contains(p.extension(path).toLowerCase());
      final bytes = size > _maxBytes || needsPreview
          ? await _preview(path)
          : await file.readAsBytes();
      if (bytes == null || bytes.length > _maxBytes) return '图片过大，请核对识别文字';
      if (_bytes + bytes.length > _maxBytes) return _full;
      final type = switch (bytes) {
        [0x89, 0x50, 0x4e, 0x47, ...] => 'image/png',
        [0xff, 0xd8, 0xff, ...] => 'image/jpeg',
        [0x52, 0x49, 0x46, 0x46, _, _, _, _, 0x57, 0x45, 0x42, 0x50, ...] =>
          'image/webp',
        _ => null,
      };
      if (type == null) return '图片格式无法识别';
      _parts[id] = core.ImagePart(
        '',
        type,
        url: 'data:$type;base64,${base64Encode(bytes)}',
      );
      _bytes += bytes.length;
      return null;
    } catch (_) {
      return '图片读取失败，请重新选择';
    }
  }

  List<core.UserContentPart> take() {
    final parts = <core.UserContentPart>[
      for (final entry in _parts.entries) ...[
        core.TextPart('下图对应附件 file_id=${entry.key}'),
        entry.value,
      ],
    ];
    _parts.clear();
    _bytes = 0;
    return parts;
  }

  // Decode at the target size. Only the request preview is downsampled.
  static Future<Uint8List?> _preview(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      const longest = 1440;
      final wide = descriptor.width >= descriptor.height;
      codec = await descriptor.instantiateCodec(
        targetWidth: wide && descriptor.width > longest ? longest : null,
        targetHeight: !wide && descriptor.height > longest ? longest : null,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
