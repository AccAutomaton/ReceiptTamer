import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/services/ocr_service.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('首次等待初始化必须返回本机引擎的实际结果，失败后允许重试', () async {
    const channel = MethodChannel('com.acautomaton.receipt.tamer/ocr');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'initialize');
      return ++calls > 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = OcrService();
    expect(await service.waitForInitialization(), isFalse);
    expect(await service.waitForInitialization(), isTrue);
    expect(calls, 2);
  });
  test('图片识别引擎不可用时结束忙碌状态，清除错误与重试均不保留旧结果', () async {
    final service = _DelayedOcrService();
    final container = ProviderContainer(
      overrides: [ocrServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(ocrProvider.notifier);
    const config = LlmBackendConfig(backendType: LlmBackendType.localMnn);
    for (final run in [
      notifier.recognizeOrderWithProgress,
      notifier.recognizeInvoiceWithProgress,
    ]) {
      final result = await run('missing.png', approvedConfig: config);
      expect(result?.success, isFalse);
      expect(container.read(ocrProvider).isLoading, isFalse);
      expect(container.read(ocrProvider).isModelLoading, isFalse);
      expect(container.read(ocrProvider).errorMessage, contains('手动填写'));
      notifier.clearError();
      expect(container.read(ocrProvider).errorMessage, isNull);
    }
    final retry = notifier.recognizeFromBytes(Uint8List(1), OcrType.order);
    service.completeNext(OcrResult.orderSuccess(shopName: '店铺', amount: 5));
    await retry;
    expect(container.read(ocrProvider).result?.shopName, '店铺');
    notifier.clearResult();
    expect(container.read(ocrProvider).result, isNull);
  });
  test('cancelled recognition cannot publish its late result', () async {
    final service = _DelayedOcrService();
    final container = ProviderContainer(
      overrides: [ocrServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(ocrProvider.notifier);
    final recognition = notifier.recognizeFromBytes(
      Uint8List.fromList([1]),
      OcrType.order,
    );
    expect(container.read(ocrProvider).isLoading, isTrue);

    notifier.cancelRecognition();
    expect(container.read(ocrProvider).isLoading, isFalse);
    expect(container.read(ocrProvider).result, isNull);

    service.completeNext(OcrResult.orderSuccess(shopName: '迟到结果', amount: 10));
    await recognition;

    expect(container.read(ocrProvider).isLoading, isFalse);
    expect(container.read(ocrProvider).result, isNull);
  });

  test('an older operation cannot overwrite a newer recognition', () async {
    final service = _DelayedOcrService();
    final container = ProviderContainer(
      overrides: [ocrServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(ocrProvider.notifier);
    final first = notifier.recognizeFromBytes(
      Uint8List.fromList([1]),
      OcrType.order,
    );
    final second = notifier.recognizeFromBytes(
      Uint8List.fromList([2]),
      OcrType.order,
    );

    service.completeAt(1, OcrResult.orderSuccess(shopName: '新结果', amount: 20));
    await second;
    expect(container.read(ocrProvider).result?.shopName, '新结果');

    service.completeAt(0, OcrResult.orderSuccess(shopName: '旧结果', amount: 10));
    await first;
    expect(container.read(ocrProvider).result?.shopName, '新结果');
  });
}

class _DelayedOcrService extends OcrService {
  @override
  Future<bool> initialize() async => false;

  final List<Completer<OcrResult>> _requests = [];

  @override
  Future<OcrResult> recognizeFromBytes(
    Uint8List imageBytes,
    OcrType type, {
    LlmBackendConfig? approvedConfig,
  }) {
    final request = Completer<OcrResult>();
    _requests.add(request);
    return request.future;
  }

  void completeNext(OcrResult result) {
    _requests.firstWhere((request) => !request.isCompleted).complete(result);
  }

  void completeAt(int index, OcrResult result) {
    _requests[index].complete(result);
  }
}
