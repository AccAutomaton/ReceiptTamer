import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/llm_backend.dart';
import '../models/ocr_result.dart';
import '../models/ocr_text_block.dart';
import '../../core/services/log_service.dart';
import '../../core/services/log_config.dart';
import 'llm_config_service.dart';
import 'llm_service.dart';

/// OCR service for text recognition using Paddle-Lite (RapidOcrAndroidOnnx)
///
/// 流程：OCR识别 → LLM结构化提取
class OcrService {
  static const MethodChannel _channel = MethodChannel(
    'com.acautomaton.receipt.tamer/ocr',
  );

  bool _isInitialized = false;
  bool _isModelAvailable = false;
  bool _isLoading = false;
  Completer<bool>? _initCompleter;
  LlmService? _llmService = LlmService();

  /// 深度转换 Map 类型（递归处理嵌套结构）
  /// 用于解决 Platform Channel 返回的 `_Map<Object?, Object?>` 类型转换问题
  static Map<String, dynamic> _deepConvertMap(Map<dynamic, dynamic> map) {
    return map.map(
      (key, value) => MapEntry(key.toString(), _deepConvertValue(value)),
    );
  }

  /// 递归转换值类型
  static dynamic _deepConvertValue(dynamic value) {
    if (value is Map) {
      return _deepConvertMap(Map<dynamic, dynamic>.from(value));
    } else if (value is List) {
      return value.map((e) => _deepConvertValue(e)).toList();
    }
    return value;
  }

  /// Initialize the OCR service (async, non-blocking)
  /// Starts background initialization and returns immediately
  Future<bool> initialize() async {
    if (_isInitialized && _isModelAvailable) return true;

    // If already initializing, return immediately (don't wait)
    if (_isLoading && _initCompleter != null) {
      logService.i(LogConfig.moduleOcr, 'OCR正在初始化中...');
      return true;
    }

    _isLoading = true;
    _initCompleter = Completer<bool>();

    // 在后台执行初始化，不阻塞主线程
    _initializeInBackground();

    return true;
  }

  /// 后台初始化，不阻塞主线程
  void _initializeInBackground() {
    Future(() async {
      try {
        // Initialize native OCR engine
        final result = await _channel.invokeMethod<bool>('initialize');

        _isInitialized = true;
        _isModelAvailable = result ?? false;

        logService.i(
          LogConfig.moduleOcr,
          'Paddle-Lite OCR初始化: ${_isModelAvailable ? "成功" : "失败"}',
        );

        _initCompleter!.complete(_isModelAvailable);
        _isLoading = false;
      } on PlatformException catch (e) {
        logService.e(
          LogConfig.moduleOcr,
          'OCR初始化失败',
          e.runtimeType,
          StackTrace.current,
        );
        _isInitialized = true;
        _isModelAvailable = false;
        _initCompleter!.complete(false);
        _isLoading = false;
      } catch (e) {
        logService.e(
          LogConfig.moduleOcr,
          'OCR初始化异常',
          e.runtimeType,
          StackTrace.current,
        );
        _isInitialized = true;
        _isModelAvailable = false;
        _initCompleter!.complete(false);
        _isLoading = false;
      }
    });
  }

  /// Wait for initialization to complete if currently loading
  /// Returns true if model is available after waiting
  Future<bool> waitForInitialization() async {
    if (_isInitialized && _isModelAvailable) return true;
    if (!_isLoading) await initialize();
    // initialize() only schedules work. A failed native load must never be
    // mistaken for a successful start by the first reader.
    final started = _initCompleter;
    return started == null ? isModelAvailable : await started.future;
  }

  /// Check if the OCR model is available
  bool get isModelAvailable => _isInitialized && _isModelAvailable;

  /// Check if LLM is available for structured extraction
  bool get isLlmAvailable => _llmService?.isInitialized ?? false;

  /// Check if model is currently loading
  bool get isModelLoading =>
      _isLoading || (_llmService?.isModelLoading ?? false);

  /// Check if architecture is not supported
  bool get archNotSupported => _llmService?.archNotSupported ?? false;

  /// Get LLM service instance
  LlmService? get llmService => _llmService ??= LlmService();

  /// Recognize text from an order image
  Future<OcrResult> recognizeOrder(String imagePath) async {
    final approvedConfig = await LlmConfigService().load();
    // Wait for initialization if still loading
    if (_isLoading) {
      logService.i(LogConfig.moduleOcr, '等待OCR模型加载完成...');
      await waitForInitialization();
    }

    // Wait for LLM if it's loading
    if (_llmService?.isModelLoading == true) {
      logService.i(LogConfig.moduleOcr, '等待LLM模型加载完成...');
      await _llmService!.waitForInitialization();
    }

    // Check architecture support
    if (_llmService?.archNotSupported == true) {
      return OcrResult.failure(
        errorMessage: 'OCR功能仅支持 arm64-v8a 架构设备',
        type: OcrType.order,
      );
    }

    if (!_isModelAvailable) {
      return OcrResult.failure(errorMessage: 'OCR模型未加载', type: OcrType.order);
    }

    try {
      final file = File(imagePath);
      if (!await file.exists()) {
        logService.w(LogConfig.moduleOcr, '图片文件不存在');
        return OcrResult.failure(errorMessage: '图片文件不存在', type: OcrType.order);
      }

      final bytes = await file.readAsBytes();
      return await _recognizeFromBytes(bytes, OcrType.order, approvedConfig);
    } catch (e) {
      return OcrResult.failure(
        errorMessage: 'OCR识别失败: ${e.toString()}',
        type: OcrType.order,
      );
    }
  }

  /// Recognize text from an invoice image
  Future<OcrResult> recognizeInvoice(String imagePath) async {
    final approvedConfig = await LlmConfigService().load();
    // Wait for initialization if still loading
    if (_isLoading) {
      logService.i(LogConfig.moduleOcr, '等待OCR模型加载完成...');
      await waitForInitialization();
    }

    // Wait for LLM if it's loading
    if (_llmService?.isModelLoading == true) {
      logService.i(LogConfig.moduleOcr, '等待LLM模型加载完成...');
      await _llmService!.waitForInitialization();
    }

    // Check architecture support
    if (_llmService?.archNotSupported == true) {
      return OcrResult.failure(
        errorMessage: 'OCR功能仅支持 arm64-v8a 架构设备',
        type: OcrType.invoice,
      );
    }

    if (!_isModelAvailable) {
      return OcrResult.failure(errorMessage: 'OCR模型未加载', type: OcrType.invoice);
    }

    try {
      final file = File(imagePath);
      if (!await file.exists()) {
        logService.w(LogConfig.moduleOcr, '图片文件不存在');
        return OcrResult.failure(
          errorMessage: '图片文件不存在',
          type: OcrType.invoice,
        );
      }

      final bytes = await file.readAsBytes();
      return await _recognizeFromBytes(bytes, OcrType.invoice, approvedConfig);
    } catch (e) {
      return OcrResult.failure(
        errorMessage: 'OCR识别失败: ${e.toString()}',
        type: OcrType.invoice,
      );
    }
  }

  /// Recognize text from image bytes
  Future<OcrResult> recognizeFromBytes(
    Uint8List imageBytes,
    OcrType type, {
    LlmBackendConfig? approvedConfig,
  }) async {
    final backendConfig = approvedConfig ?? await LlmConfigService().load();
    logService.d(
      LogConfig.moduleOcr,
      'recognizeFromBytes: type=${type == OcrType.order ? "Order" : "Invoice"}, size=${imageBytes.length} bytes',
    );
    // Wait for initialization if still loading
    if (_isLoading) {
      logService.i(LogConfig.moduleOcr, '等待OCR模型加载完成...');
      await waitForInitialization();
    }

    // Wait for LLM if it's loading
    if (_llmService?.isModelLoading == true) {
      logService.i(LogConfig.moduleOcr, '等待LLM模型加载完成...');
      await _llmService!.waitForInitialization();
    }

    // Check architecture support
    if (_llmService?.archNotSupported == true) {
      return OcrResult.failure(
        errorMessage: 'OCR功能仅支持 arm64-v8a 架构设备',
        type: type,
      );
    }

    if (!_isModelAvailable) {
      return OcrResult.failure(errorMessage: 'OCR模型未加载', type: type);
    }

    return await _recognizeFromBytes(imageBytes, type, backendConfig);
  }

  /// Get raw OCR result (text blocks with positions)
  Future<OcrRawResult> recognizeRaw(Uint8List imageBytes) async {
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'recognizeRaw',
        {'imageBytes': imageBytes},
      );

      if (result != null && result['success'] == true) {
        final textBlocks =
            (result['textBlocks'] as List<dynamic>?)
                ?.map(
                  (block) => OcrTextBlock.fromJson(
                    _deepConvertMap(Map<dynamic, dynamic>.from(block as Map)),
                  ),
                )
                .toList() ??
            [];

        return OcrRawResultFactory.success(
          textBlocks: textBlocks,
          processingTimeMs: result['processingTimeMs'] as int?,
        );
      } else {
        return OcrRawResultFactory.failure(
          errorMessage: result?['error'] as String? ?? 'OCR识别失败',
        );
      }
    } on PlatformException catch (e) {
      logService.e(
        LogConfig.moduleOcr,
        'Platform Channel调用失败',
        e.runtimeType,
        StackTrace.current,
      );
      return OcrRawResultFactory.failure(errorMessage: 'OCR调用失败: ${e.message}');
    } catch (e) {
      logService.e(
        LogConfig.moduleOcr,
        'OCR识别异常',
        e.runtimeType,
        StackTrace.current,
      );
      return OcrRawResultFactory.failure(errorMessage: 'OCR识别异常: $e');
    }
  }

  /// 执行OCR识别并使用LLM提取结构化数据
  Future<OcrResult> _recognizeFromBytes(
    Uint8List bytes,
    OcrType type,
    LlmBackendConfig approvedConfig,
  ) async {
    final totalStopwatch = Stopwatch()..start();

    logService.i(LogConfig.moduleOcr, '========== OCR Pipeline 开始 ==========');
    logService.diag(
      LogConfig.moduleOcr,
      'Type',
      type == OcrType.order ? "Order" : "Invoice",
    );
    logService.diag(LogConfig.moduleOcr, 'Image size', '${bytes.length} bytes');

    try {
      // Step 1: Get raw OCR result
      logService.d(LogConfig.moduleOcr, '步骤 1: 执行 OCR 识别...');
      final ocrStopwatch = Stopwatch()..start();
      final rawResult = await recognizeRaw(bytes);
      ocrStopwatch.stop();
      logService.diag(
        LogConfig.moduleOcr,
        'OCR recognition time',
        '${ocrStopwatch.elapsedMilliseconds}ms',
      );
      logService.diag(
        LogConfig.moduleOcr,
        'OCR text blocks',
        rawResult.textBlocks.length,
      );
      logService.diag(
        LogConfig.moduleOcr,
        'OCR full text length',
        rawResult.fullText.length,
      );

      if (!rawResult.success) {
        logService.w(LogConfig.moduleOcr, 'OCR 未能识别文本');
        return OcrResult.failure(
          errorMessage: rawResult.errorMessage ?? 'OCR识别失败',
          type: type,
        );
      }

      // Step 2: Use LLM for structured extraction
      if (_llmService != null) {
        logService.d(LogConfig.moduleOcr, '步骤 2: 执行 LLM 提取...');
        final llmStopwatch = Stopwatch()..start();
        final llmResult = await _llmService!.extractStructuredData(
          rawResult,
          type,
          approvedConfig: approvedConfig,
        );
        llmStopwatch.stop();

        totalStopwatch.stop();
        logService.diag(
          LogConfig.moduleOcr,
          'LLM extraction time',
          '${llmStopwatch.elapsedMilliseconds}ms',
        );
        logService.diag(
          LogConfig.moduleOcr,
          'Total pipeline time',
          '${totalStopwatch.elapsedMilliseconds}ms',
        );

        if (llmResult.success) {
          logService.i(LogConfig.moduleOcr, 'Pipeline 执行成功');
          return llmResult;
        }
        logService.w(LogConfig.moduleOcr, 'LLM 未能提取结构化数据');
      } else {
        logService.w(
          LogConfig.moduleOcr,
          'LLM 服务不可用 (initialized: ${_llmService?.isInitialized})',
        );
      }

      // LLM未初始化或提取失败
      return OcrResult.failure(
        errorMessage: 'LLM提取失败，请检查 AI 分析设置或模型状态',
        type: type,
      );
    } on PlatformException catch (e) {
      logService.e(
        LogConfig.moduleOcr,
        'Platform 异常',
        e.runtimeType,
        StackTrace.current,
      );
      return OcrResult.failure(
        errorMessage: 'OCR调用失败: ${e.message}',
        type: type,
      );
    } catch (e) {
      logService.e(
        LogConfig.moduleOcr,
        'OCR Pipeline 异常',
        e.runtimeType,
        StackTrace.current,
      );
      return OcrResult.failure(errorMessage: 'OCR识别异常: $e', type: type);
    }
  }

  /// Release resources
  Future<void> dispose() async {
    logService.i(LogConfig.moduleOcr, 'OCR 服务释放资源...');
    try {
      await _channel.invokeMethod('dispose');
      logService.i(LogConfig.moduleOcr, 'Native OCR 资源已释放');
    } catch (e) {
      logService.w(
        LogConfig.moduleOcr,
        '释放 Native OCR 资源时出错: ${e.runtimeType}',
      );
    }

    await _llmService?.dispose();
    _llmService = null;
    _isInitialized = false;
    _isModelAvailable = false;
    logService.i(LogConfig.moduleOcr, 'OCR 服务资源释放完成');
  }

  /// Get model information
  Map<String, dynamic> getModelInfo() {
    return {
      'isInitialized': _isInitialized,
      'isModelAvailable': _isModelAvailable,
      'isModelLoading': isModelLoading,
      'supportedFormats': ['jpg', 'jpeg', 'png'],
      'engine': 'Paddle-Lite (RapidOcrAndroidOnnx)',
      'llmAvailable': isLlmAvailable,
      'archNotSupported': archNotSupported,
      'llmInfo': _llmService?.getModelInfo(),
    };
  }
}
