part of 'backup_service.dart';

typedef _BackupEntry = ({String name, String path});
typedef _ArchiveJob = ({String zip, String manifest, List<_BackupEntry> files});
typedef _StagedFile = ({String path, int size, String digest});
typedef _StagedArchive = ({
  String manifest,
  Map<String, _StagedFile> images,
  Map<String, _StagedFile> pdfs,
});

String _mediaKey(String name, String digest) =>
    '${path.extension(name).toLowerCase()}:$digest';

// Never use an imported path to open a local file. Only consider currently
// referenced originals with a size found in the incoming archive.
Future<Map<String, String>> _indexExistingMedia(
  ({Set<String> names, Map<String, Set<int>> folders}) job,
) async {
  final result = <String, String>{};
  for (final folder in job.folders.entries) {
    if (folder.value.isEmpty) continue;
    final directory = Directory(folder.key);
    final pdfs = path.basename(directory.path) == AppConstants.pdfsFolder;
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File) continue;
      final name = path.basename(file.path);
      if (!job.names.contains(name) ||
          (path.extension(name).toLowerCase() == '.pdf') != pdfs ||
          !folder.value.contains(await file.length())) {
        continue;
      }
      final digest = await sha256.bind(file.openRead()).first;
      result[name] = _mediaKey(name, digest.toString());
    }
  }
  return result;
}

// Only paths and the small manifest cross the isolate boundary. Storing
// already compressed originals avoids building a compressed member in memory.
void _encodeArchiveInIsolate(_ArchiveJob job) {
  final output = OutputFileStream(job.zip);
  try {
    final encoder = ZipEncoder()..startEncode(output);
    encoder.add(ArchiveFile.string('manifest.json', job.manifest));
    for (final item in job.files) {
      final source = InputFileStream(item.path);
      try {
        final entry = ArchiveFile.stream(item.name, source)
          ..compression = CompressionType.none;
        encoder.add(entry, autoClose: false);
      } finally {
        source.closeSync();
      }
    }
    encoder.endEncode();
  } finally {
    output.closeSync();
  }
}

// ZIP readers may collapse duplicate names and decode an entire entry on
// .content. Work from central directory records and stream stored/DEFLATE
// entries into private, generated filenames instead.
_StagedArchive _stageArchive(({String zip, String root, bool restore}) job) {
  final input = InputFileStream(job.zip);
  try {
    final directory = ZipDirectory()..read(input);
    final images = <String, _StagedFile>{};
    final pdfs = <String, _StagedFile>{};
    const databaseName = 'database/${AppConstants.databaseName}';
    final visited = <String>{};
    String? manifest;
    for (final header in directory.fileHeaders) {
      final name = header.filename.replaceAll('\\', '/');
      if (name.endsWith('/')) continue;
      if (!visited.add(name)) {
        throw const _BackupValidationException('备份中包含重复文件');
      }
      if (name == 'manifest.json') {
        if (header.uncompressedSize > 1024 * 1024) {
          throw const _BackupValidationException('备份清单过大');
        }
        final file = _extractEntry(
          header,
          path.join(job.root, 'manifest.json'),
        );
        manifest = File(file.path).readAsStringSync();
      } else if (name == databaseName) {
        final file = _extractEntry(header, path.join(job.root, 'source.db'));
        final database = File(file.path).openSync();
        try {
          if (String.fromCharCodes(database.readSync(16)) !=
              'SQLite format 3\u0000') {
            throw const _BackupValidationException('备份数据库不是有效的 SQLite 文件');
          }
        } finally {
          database.closeSync();
        }
      } else if (name.startsWith('database/')) {
        throw const _BackupValidationException('备份中包含未知数据库文件');
      } else if (name.startsWith('images/') || name.startsWith('pdfs/')) {
        final image = name.startsWith('images/');
        final filename = BackupService._validatedArchiveFileName(
          name,
          image ? 'images/' : 'pdfs/',
        );
        (image ? images : pdfs)[filename] = _extractEntry(
          header,
          path.join(job.root, 'part_${visited.length}'),
          materialize: job.restore,
        );
      }
    }
    if (manifest == null) {
      throw _BackupValidationException(
        visited.isEmpty
            ? '压缩包为空或已损坏，请选择完整的 ZIP 备份。'
            : '缺少备份清单，请选择由 ReceiptTamer 创建的 ZIP 文件。',
      );
    }
    if (!visited.contains(databaseName)) {
      throw const _BackupValidationException('备份文件缺少 $databaseName');
    }
    return (manifest: manifest, images: images, pdfs: pdfs);
  } on _BackupValidationException {
    rethrow;
  } on FileSystemException {
    throw const _BackupValidationException('备份文件读写失败，请检查可用空间后重试。');
  } catch (_) {
    throw const _BackupValidationException('文件无法解压，请选择完整的 ZIP 备份。');
  } finally {
    input.closeSync();
  }
}

_StagedFile _extractEntry(
  ZipFileHeader header,
  String destination, {
  bool materialize = true,
}) {
  final entry = header.file!;
  if (entry.filename != header.filename ||
      (entry.flags | header.generalPurposeBitFlag) & 1 != 0 ||
      (header.externalFileAttributes >> 16) & 0xf000 == 0xa000 ||
      (header.compressionMethod != ZipFile.zipCompressionStore &&
          header.compressionMethod != ZipFile.zipCompressionDeflate)) {
    throw const _BackupValidationException('备份中包含无法读取的文件');
  }
  final raw = entry.getStream(decompress: false);
  // Validation and export self-checks still verify every byte, but don't
  // require disk space for a second full set of extracted originals.
  final output = materialize
      ? File(destination).openSync(mode: FileMode.write)
      : null;
  try {
    final target = _CheckedFileSink(output, header.uncompressedSize);
    final sink = header.compressionMethod == ZipFile.zipCompressionDeflate
        ? ZLibCodec(raw: true).decoder.startChunkedConversion(target)
        : target;
    while (!raw.isEOS) {
      final bytes = raw.readBytes(raw.length.clamp(0, 64 * 1024)).toUint8List();
      if (bytes.isEmpty) throw const FormatException('Truncated entry');
      sink.add(bytes);
    }
    sink.close();
    if (target.size != header.uncompressedSize || target.crc != header.crc32) {
      throw const _BackupValidationException('备份文件校验失败，请选择完整的 ZIP 备份。');
    }
    return (path: destination, size: target.size, digest: target.digest);
  } finally {
    output?.closeSync();
  }
}

class _CheckedFileSink implements Sink<List<int>> {
  _CheckedFileSink(this.output, this.expectedSize);
  final RandomAccessFile? output;
  final int expectedSize;
  int size = 0, crc = 0;
  late String digest;
  late final _hash = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback(
      (values) => digest = values.single.toString(),
    ),
  );

  @override
  void add(List<int> data) {
    size += data.length;
    if (size > expectedSize) throw const FormatException('Invalid entry size');
    crc = getCrc32(data, crc);
    _hash.add(data);
    output?.writeFromSync(data);
  }

  @override
  void close() => _hash.close();
}
