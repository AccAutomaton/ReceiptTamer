import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:receipt_tamer/data/services/model_asset_service.dart';

void main() {
  late Directory tempDir;
  late Directory filesDir;
  late Directory cacheDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp(
      'receipt_tamer_model_test_',
    );
    filesDir = Directory(p.join(tempDir.path, 'files'))..createSync();
    cacheDir = Directory(p.join(tempDir.path, 'cache'))..createSync();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'local zip import normalizes single root folder and validates files',
    () async {
      final zipPath = await _createModelZip(
        tempDir,
        rootName: 'Qwen3.5-0.8B-MNN-Text-Only',
      );
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
      );

      final result = await service.importZip(zipPath: zipPath);

      expect(result.installed, isTrue);
      expect(
        await File(p.join(filesDir.path, 'qwen3.5-0.8b', 'llm.mnn')).exists(),
        isTrue,
      );
      expect(
        await File(zipPath).exists(),
        isTrue,
        reason: 'user-selected source zip must not be deleted',
      );
    },
  );

  test(
    'damaged ZIP retains the original package and installed files without a staging directory',
    () async {
      final model = Directory(
        p.join(filesDir.path, ModelAssetService.modelDirName),
      )..createSync();
      await _writeModelFiles(model, weightBytes: [5, 6, 7]);
      final damaged = File(p.join(tempDir.path, 'broken.zip'))
        ..writeAsStringSync('broken');
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 3,
      );
      await expectLater(
        service.importZip(zipPath: damaged.path),
        throwsA(isA<ModelPackageException>()),
      );
      expect(await damaged.readAsString(), 'broken');
      expect(await cacheDir.list().toList(), isEmpty);
      expect(await File(p.join(model.path, 'llm.mnn.weight')).readAsBytes(), [
        5,
        6,
        7,
      ]);
    },
  );

  test(
    'legacy APK-extracted model directory is recognized as installed',
    () async {
      final legacyModelDir = Directory(
        p.join(filesDir.path, ModelAssetService.modelDirName),
      )..createSync(recursive: true);
      await _writeModelFiles(legacyModelDir, weightBytes: [1, 2, 3]);

      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
      );

      final status = await service.getStatus();

      expect(status.installed, isTrue);
      expect(status.modelPath, legacyModelDir.path);
      expect(status.sizeBytes, greaterThan(0));
    },
  );

  test(
    'online install downloads required model files from Hugging Face sources',
    () async {
      final requestedUrls = <String>[];
      final progressEvents = <ModelDownloadProgress>[];
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
        repositoryUrls: [
          Uri.parse('https://hf-mirror.com/acautomaton/model'),
          Uri.parse('https://huggingface.co/acautomaton/model'),
        ],
        client: MockClient((request) async {
          requestedUrls.add(request.url.toString());
          final fileName = request.url.pathSegments.last;
          return http.Response.bytes(_modelFileBytes(fileName), 200);
        }),
      );

      final result = await service.downloadDefaultModel(
        resume: true,
        onProgress: progressEvents.add,
      );

      expect(result.installed, isTrue);
      expect(requestedUrls, [
        'https://hf-mirror.com/acautomaton/model/resolve/main/llm_config.json?download=true',
        'https://hf-mirror.com/acautomaton/model/resolve/main/llm.mnn?download=true',
        'https://hf-mirror.com/acautomaton/model/resolve/main/llm.mnn.weight?download=true',
        'https://hf-mirror.com/acautomaton/model/resolve/main/tokenizer.txt?download=true',
      ]);
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.first.fileIndex, 1);
      expect(progressEvents.first.fileCount, 4);
      expect(progressEvents.first.sourceHost, 'hf-mirror.com');
      expect(progressEvents.last.fileName, 'tokenizer.txt');
      expect(
        await File(
          p.join(filesDir.path, 'qwen3.5-0.8b', 'tokenizer.txt'),
        ).exists(),
        isTrue,
      );
    },
  );

  test(
    'online install can use an explicitly selected repository source',
    () async {
      final requestedUrls = <String>[];
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
        repositoryUrls: [Uri.parse('https://hf-mirror.com/acautomaton/model')],
        client: MockClient((request) async {
          requestedUrls.add(request.url.toString());
          return http.Response.bytes(
            _modelFileBytes(request.url.pathSegments.last),
            200,
          );
        }),
      );

      final result = await service.downloadDefaultModel(
        repositoryUrl: Uri.parse('https://huggingface.co/acautomaton/model'),
      );

      expect(result.installed, isTrue);
      expect(
        requestedUrls.first,
        'https://huggingface.co/acautomaton/model/resolve/main/llm_config.json?download=true',
      );
      expect(
        requestedUrls.every((url) => url.startsWith('https://huggingface.co/')),
        isTrue,
      );
    },
  );

  test(
    'online install skips valid cached files and redownloads invalid files',
    () async {
      final downloadDir = Directory(
        p.join(cacheDir.path, '${ModelAssetService.modelDirName}.download'),
      )..createSync(recursive: true);
      await File(
        p.join(downloadDir.path, 'llm_config.json'),
      ).writeAsString('{}');
      await File(p.join(downloadDir.path, 'llm.mnn')).writeAsBytes([1]);
      await File(p.join(downloadDir.path, 'llm.mnn.weight')).writeAsBytes([1]);
      await File(
        p.join(downloadDir.path, 'tokenizer.txt'),
      ).writeAsString('tokenizer');

      final requestedFiles = <String>[];
      final progressEvents = <ModelDownloadProgress>[];
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 3,
        repositoryUrls: [Uri.parse('https://hf-mirror.com/acautomaton/model')],
        client: MockClient((request) async {
          requestedFiles.add(request.url.pathSegments.last);
          return http.Response.bytes(
            _modelFileBytes(request.url.pathSegments.last),
            200,
          );
        }),
      );

      final result = await service.downloadDefaultModel(
        resume: true,
        onProgress: progressEvents.add,
      );

      expect(result.installed, isTrue);
      expect(requestedFiles, ['llm.mnn.weight']);
      expect(
        progressEvents
            .where((event) => event.skipped)
            .map((event) => event.fileName),
        containsAll(['llm_config.json', 'llm.mnn', 'tokenizer.txt']),
      );
      expect(
        await File(
          p.join(filesDir.path, 'qwen3.5-0.8b', 'llm.mnn.weight'),
        ).readAsBytes(),
        [1, 2, 3],
      );
    },
  );

  test(
    'install restores existing model directory if promotion fails',
    () async {
      final installedDir = Directory(
        p.join(filesDir.path, ModelAssetService.modelDirName),
      )..createSync(recursive: true);
      await _writeModelFiles(installedDir, weightBytes: [9, 9, 9]);
      final zipPath = await _createModelZip(tempDir);
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
        beforePromoteForTesting: () async {
          throw StateError('simulated promotion failure');
        },
      );

      await expectLater(
        service.importZip(zipPath: zipPath),
        throwsA(
          predicate(
            (Object error) =>
                error.toString().contains('simulated promotion failure'),
          ),
        ),
      );

      expect(await installedDir.exists(), isTrue);
      expect(
        await File(p.join(installedDir.path, 'llm.mnn.weight')).readAsBytes(),
        [9, 9, 9],
      );
      expect(
        await Directory(
          p.join(filesDir.path, '${ModelAssetService.modelDirName}.old'),
        ).exists(),
        isFalse,
      );
    },
  );

  test('file download resumes an interrupted model file with Range', () async {
    final partialBytes = [1, 2];
    final remainingBytes = [3, 4];
    final partFile = File(
      p.join(
        cacheDir.path,
        '${ModelAssetService.modelDirName}.download',
        'llm.mnn.weight.part',
      ),
    );
    await partFile.create(recursive: true);
    await partFile.writeAsBytes(partialBytes);
    await File(
      '${partFile.path}.json',
    ).writeAsString(jsonEncode({'etag': '"weight-etag"'}));

    late Map<String, String> capturedHeaders;
    final service = ModelAssetService(
      filesDirOverride: filesDir,
      cacheDirOverride: cacheDir,
      minWeightBytes: 1,
      repositoryUrls: [Uri.parse('https://hf-mirror.com/acautomaton/model')],
      client: MockClient((request) async {
        if (request.url.pathSegments.last != 'llm.mnn.weight') {
          return http.Response.bytes(
            _modelFileBytes(request.url.pathSegments.last),
            200,
          );
        }
        capturedHeaders = request.headers;
        return http.Response.bytes(
          remainingBytes,
          206,
          headers: {'etag': '"weight-etag"', 'content-range': 'bytes 2-3/4'},
        );
      }),
    );

    final result = await service.downloadDefaultModel(resume: true);

    expect(result.installed, isTrue);
    expect(capturedHeaders['range'], 'bytes=2-');
    expect(capturedHeaders['if-range'], '"weight-etag"');
    expect(
      await File(
        p.join(filesDir.path, 'qwen3.5-0.8b', 'llm.mnn.weight'),
      ).readAsBytes(),
      [1, 2, 3, 4],
    );
  });

  test(
    'file download restarts partial file when server ignores Range',
    () async {
      final partFile = File(
        p.join(
          cacheDir.path,
          '${ModelAssetService.modelDirName}.download',
          'llm.mnn.weight.part',
        ),
      );
      await partFile.create(recursive: true);
      await partFile.writeAsBytes([1, 2]);
      await File(
        '${partFile.path}.json',
      ).writeAsString(jsonEncode({'etag': '"weight-etag"'}));

      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
        repositoryUrls: [Uri.parse('https://hf-mirror.com/acautomaton/model')],
        client: MockClient((request) async {
          if (request.url.pathSegments.last != 'llm.mnn.weight') {
            return http.Response.bytes(
              _modelFileBytes(request.url.pathSegments.last),
              200,
            );
          }
          return http.Response.bytes([9], 200, headers: {'etag': '"new-etag"'});
        }),
      );

      final result = await service.downloadDefaultModel(resume: true);

      expect(result.installed, isTrue);
      expect(
        await File(
          p.join(filesDir.path, 'qwen3.5-0.8b', 'llm.mnn.weight'),
        ).readAsBytes(),
        [9],
      );
    },
  );

  test('download cancellation keeps partial progress for retry', () async {
    var cancelRequested = false;
    final service = ModelAssetService(
      filesDirOverride: filesDir,
      cacheDirOverride: cacheDir,
      minWeightBytes: 1,
      repositoryUrls: [Uri.parse('https://hf-mirror.com/acautomaton/model')],
      client: _ChunkedClient([
        [1, 2],
        [3, 4],
      ]),
    );

    await expectLater(
      service.downloadDefaultModel(
        shouldCancel: () => cancelRequested,
        onProgress: (_) => cancelRequested = true,
      ),
      throwsA(isA<ModelDownloadCancelledException>()),
    );

    final downloadDir = p.join(
      cacheDir.path,
      '${ModelAssetService.modelDirName}.download',
    );
    expect(
      await File(p.join(downloadDir, 'llm_config.json.part')).readAsBytes(),
      [1, 2],
    );
    expect(
      await File(p.join(downloadDir, 'llm_config.json')).exists(),
      isFalse,
    );
  });
  test(
    'a cancelled response supplies its own validator to the next install',
    () async {
      final url = Uri.parse('https://example.invalid/demo');
      var first = true;
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 3,
        repositoryUrls: [url],
        client: _ResponseClient((request) async {
          final name = request.url.pathSegments.last;
          if (name != 'llm.mnn.weight') {
            final bytes = _modelFileBytes(name);
            return http.StreamedResponse(
              Stream.value(bytes),
              200,
              contentLength: bytes.length,
            );
          }
          if (first) {
            first = false;
            return http.StreamedResponse(
              Stream.fromIterable([
                [1, 2],
                [3],
              ]),
              200,
              contentLength: 3,
              headers: {'etag': '"qa1"'},
            );
          }
          expect(request.headers['range'], 'bytes=2-');
          expect(request.headers['if-range'], '"qa1"');
          return http.StreamedResponse(
            Stream.value([3]),
            206,
            headers: {'content-range': 'bytes 2-2/3', 'etag': '"qa1"'},
          );
        }),
      );
      final cancel = ModelDownloadCancellation();
      await expectLater(
        service.downloadDefaultModel(
          cancellation: cancel,
          onProgress: (event) {
            if (event.fileName == 'llm.mnn.weight') {
              expect(event.totalBytes, 3);
              expect(event.downloadedBytes, 2);
              cancel.cancel();
            }
          },
        ),
        throwsA(isA<ModelDownloadCancelledException>()),
      );
      expect((await service.getStatus()).installed, isFalse);
      final result = await service.downloadDefaultModel();
      expect(
        await File(p.join(result.modelPath, 'llm.mnn.weight')).readAsBytes(),
        [1, 2, 3],
      );
      expect((await Directory(result.modelPath).list().length), 4);
      expect(await service.getExistingDownloadSize(), 0);
    },
  );

  test(
    'user cancellation aborts even before headers, without mirror fallback',
    () async {
      final arrived = Completer<void>();
      final cancel = ModelDownloadCancellation();
      var requests = 0;
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        client: _ResponseClient((request) async {
          requests++;
          arrived.complete();
          await (request as http.AbortableRequest).abortTrigger;
          throw http.RequestAbortedException(request.url);
        }),
      );
      final work = service.downloadDefaultModel(cancellation: cancel);
      await arrived.future;
      cancel.cancel();
      await expectLater(
        work.timeout(const Duration(seconds: 2)),
        throwsA(isA<ModelDownloadCancelledException>()),
      );
      expect(requests, 1);
      expect((await service.getStatus()).installed, isFalse);
    },
  );

  test(
    'truncated response cannot replace an installed model or claim success',
    () async {
      final model = Directory(
        p.join(filesDir.path, ModelAssetService.modelDirName),
      )..createSync();
      await _writeModelFiles(model, weightBytes: [9, 9, 9]);
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        minWeightBytes: 1,
        repositoryUrls: [Uri.parse('https://example.invalid/demo')],
        client: _ResponseClient((request) async {
          final name = request.url.pathSegments.last;
          final bytes = _modelFileBytes(name);
          return http.StreamedResponse(
            Stream.value(bytes),
            200,
            contentLength: name == 'llm.mnn.weight' ? 100 : bytes.length,
          );
        }),
      );
      await expectLater(service.downloadDefaultModel(), throwsFormatException);
      expect(await File(p.join(model.path, 'llm.mnn.weight')).readAsBytes(), [
        9,
        9,
        9,
      ]);
      expect((await service.getStatus()).installed, isTrue);
    },
  );

  test(
    'unknown-length download still reports current bytes and can be cancelled',
    () async {
      final cancel = ModelDownloadCancellation();
      final service = ModelAssetService(
        filesDirOverride: filesDir,
        cacheDirOverride: cacheDir,
        client: _ResponseClient(
          (_) async => http.StreamedResponse(Stream.value([1, 2, 3]), 200),
        ),
      );
      await expectLater(
        service.downloadDefaultModel(
          cancellation: cancel,
          onProgress: (event) {
            expect(event.totalBytes, 0);
            expect(event.downloadedBytes, 3);
            cancel.cancel();
          },
        ),
        throwsA(isA<ModelDownloadCancelledException>()),
      );
    },
  );
}

Future<String> _createModelZip(
  Directory tempDir, {
  String rootName = 'qwen3.5-0.8b',
}) async {
  final modelDir = Directory(p.join(tempDir.path, rootName))..createSync();
  await _writeModelFiles(modelDir);

  final zipPath = p.join(
    tempDir.path,
    '${DateTime.now().microsecondsSinceEpoch}.zip',
  );
  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  encoder.addDirectorySync(modelDir, includeDirName: true);
  encoder.closeSync();
  return zipPath;
}

Future<void> _writeModelFiles(
  Directory modelDir, {
  List<int> weightBytes = const [1, 2, 3],
}) async {
  await File(p.join(modelDir.path, 'llm_config.json')).writeAsString('{}');
  await File(p.join(modelDir.path, 'llm.mnn')).writeAsBytes([1]);
  await File(p.join(modelDir.path, 'llm.mnn.weight')).writeAsBytes(weightBytes);
  await File(p.join(modelDir.path, 'tokenizer.txt')).writeAsString('tokenizer');
}

List<int> _modelFileBytes(String fileName) {
  switch (fileName) {
    case 'llm_config.json':
      return utf8.encode('{}');
    case 'llm.mnn':
      return [1];
    case 'llm.mnn.weight':
      return [1, 2, 3];
    case 'tokenizer.txt':
      return utf8.encode('tokenizer');
    default:
      return utf8.encode('unexpected $fileName');
  }
}

class _ChunkedClient extends http.BaseClient {
  final List<List<int>> chunks;

  _ChunkedClient(this.chunks);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final controller = StreamController<List<int>>();
    Future<void>(() async {
      for (final chunk in chunks) {
        controller.add(chunk);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await controller.close();
    });
    final totalLength = chunks.fold<int>(
      0,
      (total, chunk) => total + chunk.length,
    );
    return http.StreamedResponse(
      controller.stream,
      200,
      contentLength: totalLength,
    );
  }
}

class _ResponseClient extends http.BaseClient {
  _ResponseClient(this.respond);
  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      respond(request);
}
