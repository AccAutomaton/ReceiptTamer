import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/services/log_config.dart';
import '../../core/services/log_service.dart';
import 'file_service.dart';

enum ModelAssetState { missing, installed, invalid, downloading }

class ModelAssetStatus {
  final ModelAssetState state;
  final String modelPath;
  final int sizeBytes;
  final String? errorMessage;

  const ModelAssetStatus({
    required this.state,
    required this.modelPath,
    this.sizeBytes = 0,
    this.errorMessage,
  });

  bool get installed => state == ModelAssetState.installed;
}

class ModelInstallResult {
  final bool installed;
  final String modelPath;
  final int sizeBytes;

  const ModelInstallResult({
    required this.installed,
    required this.modelPath,
    required this.sizeBytes,
  });
}

class ModelDownloadCancelledException implements Exception {
  const ModelDownloadCancelledException();

  @override
  String toString() => 'Model download cancelled';
}

/// Messages produced by our own package checks are safe to display as-is.
class ModelPackageException extends FormatException {
  const ModelPackageException(super.message);
}

class ModelImportCancelledException implements Exception {
  const ModelImportCancelledException();
}

/// May abort the active request before response headers or a body chunk arrive.
class ModelDownloadCancellation {
  final _stop = Completer<void>();
  bool get cancelled => _stop.isCompleted;
  void cancel() {
    if (!cancelled) _stop.complete();
  }
}

class ModelDownloadProgress {
  // These values describe the current file. The server does not announce the
  // size of the next file until it is requested. A zero total is indeterminate.
  final int downloadedBytes;
  final int totalBytes;
  final double progress;
  final int speedBytesPerSecond;
  final bool wasResumed;
  final int fileIndex;
  final int fileCount;
  final String fileName;
  final String sourceHost;
  final bool skipped;

  const ModelDownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.progress,
    required this.speedBytesPerSecond,
    required this.wasResumed,
    required this.fileIndex,
    required this.fileCount,
    required this.fileName,
    required this.sourceHost,
    this.skipped = false,
  });
}

class ModelAssetService {
  static const String modelDirName = 'qwen3.5-0.8b';
  static const List<String> requiredModelFiles = [
    'llm_config.json',
    'llm.mnn',
    'llm.mnn.weight',
    'tokenizer.txt',
  ];

  static final Uri hfMirrorRepositoryUrl = Uri.parse(
    'https://hf-mirror.com/acautomaton/Qwen3.5-0.8B-MNN-Text-Only',
  );
  static final Uri huggingFaceRepositoryUrl = Uri.parse(
    'https://huggingface.co/acautomaton/Qwen3.5-0.8B-MNN-Text-Only',
  );

  static final List<Uri> defaultRepositoryUrls = [
    hfMirrorRepositoryUrl,
    huggingFaceRepositoryUrl,
  ];

  final http.Client _client;
  final List<Uri> _repositoryUrls;
  final Directory? _filesDirOverride;
  final Directory? _cacheDirOverride;
  final int minWeightBytes;
  final Future<void> Function()? disposeBeforeDelete;
  final Future<void> Function()? beforePromoteForTesting;
  final ServiceLogSink _logSink;

  ModelAssetService({
    http.Client? client,
    List<Uri>? repositoryUrls,
    this._filesDirOverride,
    this._cacheDirOverride,
    ServiceLogSink? logSink,
    this.minWeightBytes = 400000000,
    this.disposeBeforeDelete,
    this.beforePromoteForTesting,
  }) : _client = client ?? http.Client(),
       _repositoryUrls = repositoryUrls ?? defaultRepositoryUrls,
       _logSink = logSink ?? defaultServiceLogSink;

  void dispose() => _client.close();

  Future<ModelAssetStatus> getStatus() async {
    final modelDir = await _modelDir();
    if (!await modelDir.exists()) {
      return ModelAssetStatus(
        state: ModelAssetState.missing,
        modelPath: modelDir.path,
      );
    }
    final size = await _directorySize(modelDir);
    final valid = await _isModelDirValid(modelDir);
    return ModelAssetStatus(
      state: valid ? ModelAssetState.installed : ModelAssetState.invalid,
      modelPath: modelDir.path,
      sizeBytes: size,
      errorMessage: valid ? null : '模型文件不完整',
    );
  }

  Future<ModelInstallResult> downloadDefaultModel({
    bool resume = true,
    Uri? repositoryUrl,
    void Function(ModelDownloadProgress progress)? onProgress,
    bool Function()? shouldCancel,
    ModelDownloadCancellation? cancellation,
    void Function()? onInstalling,
  }) async {
    bool cancelled() =>
        cancellation?.cancelled == true || shouldCancel?.call() == true;
    Object? lastError;
    final repositories = repositoryUrl != null
        ? [repositoryUrl]
        : _repositoryUrls;
    for (final repositoryUrl in repositories) {
      try {
        _logI('开始下载本地 MNN 模型: 下载源=${repositoryUrl.host}, 断点续传=$resume');
        final modelDir = await _downloadRepositoryToCache(
          repositoryUrl,
          resume: resume,
          onProgress: onProgress,
          shouldCancel: cancelled,
          abortTrigger: cancellation?._stop.future,
        );
        _throwIfCancelled(cancelled);
        onInstalling?.call();
        final result = await _installModelDirectory(
          modelDir,
          appOwnedSource: true,
        );
        _logI(
          '本地 MNN 模型下载完成: 下载源=${repositoryUrl.host}, '
          'sizeBytes=${result.sizeBytes}',
        );
        return result;
      } on ModelDownloadCancelledException {
        _logW('本地 MNN 模型下载已取消: 下载源=${repositoryUrl.host}');
        rethrow;
      } on http.RequestAbortedException {
        throw const ModelDownloadCancelledException();
      } catch (e, stackTrace) {
        _throwIfCancelled(cancelled);
        lastError = e;
        _logW('模型下载失败，尝试下一个源: $repositoryUrl, error=$e');
        _logD(stackTrace.toString());
      }
    }
    throw lastError ?? StateError('未配置下载源');
  }

  Future<int> getExistingDownloadSize() async {
    final cacheDir = await _cacheDir();
    final downloadDir = Directory(
      path.join(cacheDir.path, '$modelDirName.download'),
    );
    if (!await downloadDir.exists()) return 0;
    var total = 0;
    await for (final entity in downloadDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File &&
          (entity.path.endsWith('.part') ||
              requiredModelFiles.contains(path.basename(entity.path)))) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<ModelInstallResult> importZip({
    String? zipPath,
    void Function()? onInstalling,
  }) async {
    String? selectedPath = zipPath;
    if (selectedPath == null) {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (result == null || result.files.isEmpty) {
        throw const ModelImportCancelledException();
      }
      selectedPath = result.files.single.path;
    }
    if (selectedPath == null || selectedPath.isEmpty) {
      throw const ModelPackageException('无法读取所选文件');
    }

    final sourceZip = File(selectedPath);
    if (!await sourceZip.exists()) {
      throw const ModelPackageException('找不到所选文件，请重新选择');
    }

    onInstalling?.call();
    _logI('开始导入本地 MNN 模型 ZIP: fileName=${path.basename(selectedPath)}');
    return _installZip(sourceZip);
  }

  Future<bool> deleteDownloadedModel() async {
    await disposeBeforeDelete?.call();
    final dir = await _modelDir();
    _logI('开始删除本地模型: modelDir=${dir.path}');
    if (!await dir.exists()) {
      _logW('本地模型目录不存在，无需删除: modelDir=${dir.path}');
      return false;
    }
    await dir.delete(recursive: true);
    _logI('本地模型已删除: modelDir=${dir.path}');
    return true;
  }

  Future<int> getDownloadedModelSize() async {
    return _directorySize(await _modelDir());
  }

  Future<Directory> _downloadRepositoryToCache(
    Uri repositoryUrl, {
    required bool resume,
    void Function(ModelDownloadProgress progress)? onProgress,
    bool Function()? shouldCancel,
    Future<void>? abortTrigger,
  }) async {
    final cacheDir = await _cacheDir();
    final downloadDir = Directory(
      path.join(cacheDir.path, '$modelDirName.download'),
    );
    await downloadDir.create(recursive: true);

    for (var index = 0; index < requiredModelFiles.length; index++) {
      _throwIfCancelled(shouldCancel);
      final fileName = requiredModelFiles[index];
      final fileIndex = index + 1;
      final fileUrl = _resolveModelFileUrl(repositoryUrl, fileName);
      final targetFile = File(path.join(downloadDir.path, fileName));

      if (resume && await _isModelFileValid(targetFile, fileName)) {
        _logI('跳过已验证模型文件: fileName=$fileName, 下载源=${repositoryUrl.host}');
        final bytes = await targetFile.length();
        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: bytes,
            totalBytes: bytes,
            progress: 1.0,
            speedBytesPerSecond: 0,
            wasResumed: true,
            fileIndex: fileIndex,
            fileCount: requiredModelFiles.length,
            fileName: fileName,
            sourceHost: repositoryUrl.host,
            skipped: true,
          ),
        );
        continue;
      }

      await _downloadFileToCache(
        fileUrl,
        targetFile,
        resume: resume,
        abortTrigger: abortTrigger,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
        fileIndex: fileIndex,
        fileCount: requiredModelFiles.length,
        fileName: fileName,
        sourceHost: repositoryUrl.host,
      );
      if (!await _isModelFileValid(targetFile, fileName)) {
        throw StateError('模型文件校验失败: $fileName');
      }
      _logI('模型文件校验通过: fileName=$fileName');
    }

    return downloadDir;
  }

  Future<File> _downloadFileToCache(
    Uri url,
    File targetFile, {
    required bool resume,
    Future<void>? abortTrigger,
    void Function(ModelDownloadProgress progress)? onProgress,
    bool Function()? shouldCancel,
    required int fileIndex,
    required int fileCount,
    required String fileName,
    required String sourceHost,
  }) async {
    _throwIfCancelled(shouldCancel);
    await targetFile.parent.create(recursive: true);

    final partFile = File('${targetFile.path}.part');
    final metaFile = File('${partFile.path}.json');

    if (!resume) {
      await _deleteIfExists(partFile);
      await _deleteIfExists(metaFile);
    }

    final metadata = await _readDownloadMetadata(metaFile);
    if (metadata['url'] != null && metadata['url'] != url.toString()) {
      // Never append bytes from another mirror. Keep them until the new
      // source returns an accepted response.
      metadata.clear();
    }

    final timeout = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      url,
      abortTrigger: abortTrigger == null
          ? timeout.future
          : Future.any([timeout.future, abortTrigger]),
    );
    request.headers['accept-encoding'] = 'identity';
    final partLength = await partFile.exists() ? await partFile.length() : 0;
    final strongEtag = metadata['etag']?.startsWith('W/') == true
        ? null
        : metadata['etag'];
    final validator = strongEtag ?? metadata['lastModified'];

    if (resume && partLength > 0 && validator != null) {
      request.headers['range'] = 'bytes=$partLength-';
      request.headers['if-range'] = validator;
    }

    _logI(
      '开始下载模型文件: fileName=$fileName, 下载源=$sourceHost, '
      'partBytes=$partLength, Range=${request.headers['range'] ?? 'none'}',
    );
    _throwIfCancelled(shouldCancel);
    const idleLimit = Duration(seconds: 30);
    final response = await _client
        .send(request)
        .timeout(
          idleLimit,
          onTimeout: () {
            timeout.complete();
            throw TimeoutException('连接下载源超时');
          },
        );
    final appending =
        response.statusCode == 206 && request.headers.containsKey('range');
    final restarting = response.statusCode == 200;
    _logI(
      '模型文件响应: fileName=$fileName, HTTP ${response.statusCode}, '
      '断点续传=$appending, 重新下载=$restarting',
    );
    if (!appending && !restarting) {
      await response.stream.listen(null).cancel();
      if (response.statusCode == 416 && request.headers.containsKey('range')) {
        // A cancelled request may have written the entire file before promotion.
        return _downloadFileToCache(
          url,
          targetFile,
          resume: false,
          onProgress: onProgress,
          shouldCancel: shouldCancel,
          abortTrigger: abortTrigger,
          fileIndex: fileIndex,
          fileCount: fileCount,
          fileName: fileName,
          sourceHost: sourceHost,
        );
      }
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final startingBytes = appending ? partLength : 0;
    final totalBytes = _resolveTotalBytes(response, startingBytes);
    if (appending) {
      final range = RegExp(
        r'^bytes (\d+)-(\d+)/(\d+)$',
        caseSensitive: false,
      ).firstMatch(response.headers['content-range'] ?? '');
      final newValidator = strongEtag != null
          ? response.headers['etag']
          : response.headers['last-modified'];
      if (range == null ||
          int.tryParse(range[1]!) != partLength ||
          int.tryParse(range[2]!) != totalBytes - 1 ||
          totalBytes <= startingBytes ||
          (newValidator != null && newValidator != validator)) {
        await response.stream.listen(null).cancel();
        await _deleteIfExists(metaFile);
        throw const FormatException('下载位置不一致，请重新下载');
      }
    }

    // Persist the validator before writing any bytes. On cancellation the next
    // request can safely send Range + If-Range for this exact source.
    if (!appending) await _deleteIfExists(partFile);
    final etag =
        response.headers['etag'] ?? (appending ? metadata['etag'] : null);
    final modified =
        response.headers['last-modified'] ??
        (appending ? metadata['lastModified'] : null);
    await metaFile.writeAsString(
      jsonEncode({
        'etag': ?etag,
        'lastModified': ?modified,
        'url': url.toString(),
      }),
      flush: true,
    );
    var downloadedBytes = startingBytes;
    var speedBytesPerSecond = 0;
    var lastBytes = downloadedBytes;
    final speedStopwatch = Stopwatch()..start();
    final sink = partFile.openWrite(
      mode: appending ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in response.stream.timeout(idleLimit)) {
        _throwIfCancelled(shouldCancel);
        if (totalBytes > 0 && downloadedBytes + chunk.length > totalBytes) {
          throw const FormatException('模型文件长度异常');
        }
        sink.add(chunk);
        downloadedBytes += chunk.length;

        if (speedStopwatch.elapsedMilliseconds >= 500) {
          final elapsed = speedStopwatch.elapsedMilliseconds;
          speedBytesPerSecond =
              ((downloadedBytes - lastBytes) * 1000 ~/ elapsed);
          lastBytes = downloadedBytes;
          speedStopwatch.reset();
        }

        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes,
            progress: totalBytes > 0 ? downloadedBytes / totalBytes : 0,
            speedBytesPerSecond: speedBytesPerSecond,
            wasResumed: appending,
            fileIndex: fileIndex,
            fileCount: fileCount,
            fileName: fileName,
            sourceHost: sourceHost,
          ),
        );
        _throwIfCancelled(shouldCancel);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    _throwIfCancelled(shouldCancel);
    if (totalBytes > 0 && downloadedBytes != totalBytes) {
      throw const FormatException('模型下载不完整，可重试续传');
    }
    await _deleteIfExists(targetFile);
    await partFile.rename(targetFile.path);
    await _deleteIfExists(metaFile);
    _logI(
      '模型文件下载完成: fileName=$fileName, bytes=$downloadedBytes, '
      '断点续传=$appending',
    );
    return targetFile;
  }

  Uri _resolveModelFileUrl(Uri repositoryUrl, String fileName) {
    final basePath = repositoryUrl.path.replaceAll(RegExp(r'/+$'), '');
    return repositoryUrl.replace(
      path: '$basePath/resolve/main/$fileName',
      queryParameters: {'download': 'true'},
    );
  }

  int _resolveTotalBytes(http.StreamedResponse response, int startingBytes) {
    final contentRange = response.statusCode == 206
        ? response.headers['content-range']
        : null;
    if (contentRange != null) {
      final slashIndex = contentRange.lastIndexOf('/');
      if (slashIndex >= 0 && slashIndex < contentRange.length - 1) {
        final parsed = int.tryParse(contentRange.substring(slashIndex + 1));
        if (parsed != null && parsed > 0) return parsed;
      }
    }
    final length = response.contentLength;
    return length == null ? 0 : startingBytes + length;
  }

  // Read the selected ZIP without making a second copy of the weights.
  // Check each output before promotion so short writes cannot look installed.
  static Future<void> _extract(String zip, String output) =>
      Isolate.run(() async {
        final input = InputFileStream(zip);
        try {
          final archive = ZipDecoder().decodeStream(input);
          if (archive.isEmpty) {
            throw const ModelPackageException('ZIP 为空或已损坏，请更换文件。');
          }
          for (final entry in archive) {
            if (entry.isSymbolicLink) {
              throw const ModelPackageException('模型包中包含链接');
            }
            if (!entry.isFile) continue;
            final target = path.normalize(
              path.join(output, entry.name.replaceAll('\\', '/')),
            );
            if (!path.isWithin(output, target)) {
              throw const ModelPackageException('模型包目录无效');
            }
            final file = File(target);
            await file.parent.create(recursive: true);
            final stream = OutputFileStream(target);
            try {
              entry.writeContent(stream);
            } finally {
              await stream.close();
            }
            if (await file.length() != entry.size) {
              throw const ModelPackageException('ZIP 文件不完整');
            }
          }
        } finally {
          await input.close();
        }
      });

  Future<ModelInstallResult> _installZip(File zipFile) async {
    final cacheDir = await _cacheDir();
    final extractDir = Directory(
      path.join(
        cacheDir.path,
        'model_extract_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );

    try {
      _logI('开始解压模型 ZIP: fileName=${path.basename(zipFile.path)}');
      await _deleteDirectoryIfExists(extractDir);
      await extractDir.create(recursive: true);
      await _extract(zipFile.path, extractDir.path);

      final extractedModelDir = await _findExtractedModelDir(extractDir);
      if (extractedModelDir == null) {
        throw const ModelPackageException('ZIP 中缺少完整的 MNN 模型文件');
      }
      _logI('模型 ZIP 解压校验通过: modelDir=${extractedModelDir.path}');

      return await _installModelDirectory(
        extractedModelDir,
        appOwnedSource: false,
      );
    } finally {
      await _deleteDirectoryIfExists(extractDir);
    }
  }

  Future<ModelInstallResult> _installModelDirectory(
    Directory sourceDir, {
    required bool appOwnedSource,
  }) async {
    final filesDir = await _filesDir();
    final stagingDir = Directory(
      path.join(filesDir.path, '$modelDirName.installing'),
    );
    final finalDir = await _modelDir();
    final backupDir = Directory(path.join(filesDir.path, '$modelDirName.old'));

    try {
      _logI('开始原子替换模型目录: target=${finalDir.path}');
      await _deleteDirectoryIfExists(stagingDir);
      await stagingDir.create(recursive: true);
      await _copyDirectory(sourceDir, stagingDir);

      if (!await _isModelDirValid(stagingDir)) {
        throw StateError('模型文件校验失败');
      }

      var backupCreated = false;
      try {
        await _deleteDirectoryIfExists(backupDir);
        if (await finalDir.exists()) {
          await disposeBeforeDelete?.call();
          await finalDir.rename(backupDir.path);
          backupCreated = true;
        }
        await beforePromoteForTesting?.call();
        await stagingDir.rename(finalDir.path);
        backupCreated = false;
        try {
          await _deleteDirectoryIfExists(backupDir);
        } catch (e, stackTrace) {
          _logW('删除旧模型备份目录失败: $e');
          _logD(stackTrace.toString());
        }
      } catch (_) {
        if (backupCreated) {
          await _restoreModelBackup(backupDir, finalDir);
        }
        rethrow;
      }

      final size = await _directorySize(finalDir);
      _logI('模型目录原子替换完成: target=${finalDir.path}, sizeBytes=$size');
      return ModelInstallResult(
        installed: true,
        modelPath: finalDir.path,
        sizeBytes: size,
      );
    } finally {
      await _deleteDirectoryIfExists(stagingDir);
      if (appOwnedSource) {
        await _deleteDirectoryIfExists(sourceDir);
      }
    }
  }

  Future<void> _restoreModelBackup(
    Directory backupDir,
    Directory finalDir,
  ) async {
    if (!await backupDir.exists() || await finalDir.exists()) return;
    try {
      await backupDir.rename(finalDir.path);
    } catch (e, stackTrace) {
      _logE('恢复旧模型目录失败', e, stackTrace);
      rethrow;
    }
  }

  Future<Directory?> _findExtractedModelDir(Directory extractDir) async {
    if (await _isModelDirValid(extractDir)) {
      return extractDir;
    }

    final candidates = <Directory>[];
    await for (final entity in extractDir.list(
      recursive: false,
      followLinks: false,
    )) {
      if (entity is Directory && await _isModelDirValid(entity)) {
        candidates.add(entity);
      }
    }
    if (candidates.length == 1) return candidates.single;
    return null;
  }

  Future<bool> _isModelDirValid(Directory dir) async {
    for (final fileName in requiredModelFiles) {
      if (!await _isModelFileValid(
        File(path.join(dir.path, fileName)),
        fileName,
      )) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _isModelFileValid(File file, String fileName) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final length = await file.length();
    if (length <= 0) return false;
    if (fileName == 'llm.mnn.weight') {
      return length >= minWeightBytes;
    }
    if (fileName == 'llm_config.json') {
      try {
        if (jsonDecode(await file.readAsString()) is! Map) return false;
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  void _throwIfCancelled(bool Function()? shouldCancel) {
    if (shouldCancel?.call() == true) {
      throw const ModelDownloadCancelledException();
    }
  }

  Future<Directory> _filesDir() async {
    if (_filesDirOverride != null) return _filesDirOverride;
    return Directory(await FileService().getFilesDirPath());
  }

  Future<Directory> _cacheDir() async {
    if (_cacheDirOverride != null) return _cacheDirOverride;
    return getTemporaryDirectory();
  }

  Future<Directory> _modelDir() async {
    final filesDir = await _filesDir();
    return Directory(path.join(filesDir.path, modelDirName));
  }

  Future<Map<String, String>> _readDownloadMetadata(File file) async {
    if (!await file.exists()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        );
      }
    } catch (_) {
      return {};
    }
    return {};
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await for (final entity in source.list(
      recursive: false,
      followLinks: false,
    )) {
      final targetPath = path.join(
        destination.path,
        path.basename(entity.path),
      );
      if (entity is Directory) {
        final targetDir = Directory(targetPath);
        await targetDir.create(recursive: true);
        await _copyDirectory(entity, targetDir);
      } else if (entity is File) {
        await entity.copy(targetPath);
      }
    }
  }

  Future<int> _directorySize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _deleteDirectoryIfExists(Directory dir) async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  void _logD(String message) {
    _logSink('D', LogConfig.moduleLlm, message);
  }

  void _logI(String message) {
    _logSink('I', LogConfig.moduleLlm, message);
  }

  void _logW(String message) {
    _logSink('W', LogConfig.moduleLlm, message);
  }

  void _logE(String message, Object error, StackTrace stackTrace) {
    _logSink('E', LogConfig.moduleLlm, message, error, stackTrace);
  }
}
