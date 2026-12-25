import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logger/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'log_config.dart';
import 'package:receipt_tamer/data/services/file_service.dart';

typedef ServiceLogSink =
    void Function(
      String level,
      String module,
      String message, [
      Object? error,
      StackTrace? stackTrace,
    ]);

void defaultServiceLogSink(
  String level,
  String module,
  String message, [
  Object? error,
  StackTrace? stackTrace,
]) {
  switch (level.toUpperCase()) {
    case 'D':
      logService.d(module, message);
      break;
    case 'W':
      logService.w(module, message);
      break;
    case 'E':
      logService.e(module, message, error, stackTrace);
      break;
    case 'I':
    default:
      logService.i(module, message);
  }
}

/// 自定义日志打印器 - 统一格式
class AppLogPrinter extends LogPrinter {
  // Production and exported logs accept only known operation labels. Never
  // infer "safe" content by trying to mask arbitrary OCR, paths or exceptions.
  static const _modules = {
    'APP',
    'DB',
    'FILE',
    'LLM',
    'OCR',
    'BACKUP',
    'SHARE',
    'UPDATE',
    'UI',
  };
  static const _actions = [
    'Flutter 应用启动',
    'LogService 初始化完成',
    '订单已插入',
    '订单已更新',
    '订单已删除',
    '发票已插入',
    '发票已更新',
    '发票已删除',
    '所有订单已删除',
    '所有发票已删除',
    '创建数据库表',
    '数据库升级',
    '数据库初始化',
    '数据库版本',
    '数据库已关闭',
    '清理文件',
    '备份验证',
    '备份文件已保存',
    '创建备份',
    '覆盖还原',
    '增量还原',
    '备份还原',
    '开始导出日志',
    '日志已导出',
    '导出日志失败',
    '所有日志已清除',
    '模型下载',
    '模型加载',
    '模型初始化',
    '模型导入',
    '导入模型',
    'OCR',
    'MNN',
    '生成发票',
    '生成用餐',
    '生成明细',
    '导出报销',
    '保存文件',
    '下载目录保存失败',
    '复制文件',
    '保存到下载目录',
    '复制到下载目录',
    '加载用餐证明图片',
    '加载发票',
    '分享文件',
    '打开文件',
    '清除日志',
    '助手文件核对',
  ];
  static final _tag = RegExp(r'^\[([A-Z]+)\]\s*');
  static final _metric = RegExp(
    r'^\[DIAG\] ([a-z_]{2,64}_(?:ms|count|bytes|pages|items)): ([0-9]{1,10})$',
  );

  static String _safeMessage(LogEvent event) {
    final raw = event.message.toString();
    final tag = _tag.firstMatch(raw);
    final module = _modules.contains(tag?[1]) ? tag![1] : 'APP';
    final body = raw.substring(tag?.end ?? 0);
    if (_metric.hasMatch(body)) return '[$module] $body';
    final action = _actions.firstWhere(body.startsWith, orElse: () => '模块事件');
    final category = switch (event.error) {
      null => '',
      FileSystemException() => ' (文件系统)',
      PlatformException() => ' (平台)',
      FormatException() => ' (格式)',
      TimeoutException() => ' (超时)',
      StateError() => ' (状态)',
      _ => ' (异常)',
    };
    return '[$module] $action$category';
  }

  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');
  static final RegExp _diagMessagePattern = RegExp(
    r'^\[([A-Z]+)\]\s+\[DIAG\]\s*(.*)$',
  );

  @override
  List<String> log(LogEvent event) {
    final timestamp = _dateFormat.format(event.time);
    var level = _levelToString(event.level);
    var message = _safeMessage(event);

    final diagMatch = _diagMessagePattern.firstMatch(message);
    if (diagMatch != null) {
      final module = diagMatch.group(1)!;
      final diagMessage = diagMatch.group(2) ?? '';
      level = 'DIAG';
      message = '[$module] $diagMessage';
    }

    // 格式: [时间] [级别] [模块] 消息
    final formattedMessage = '[$timestamp] [$level] $message';

    return [formattedMessage];
  }

  String _levelToString(Level level) {
    switch (level) {
      case Level.debug:
        return 'DEBUG';
      case Level.info:
        return 'INFO';
      case Level.warning:
        return 'WARN';
      case Level.error:
        return 'ERROR';
      case Level.fatal:
        return 'FATAL';
      case Level.trace:
        return 'TRACE';
      default:
        return 'UNKNOWN';
    }
  }
}

/// 文件输出器 - 支持按日期轮转和大小限制
class FileLogOutput extends LogOutput {
  final String? basePath;
  final int maxFileSize;
  final int maxFiles;
  final int retentionDays;
  final int bufferSize;

  File? _currentFile;
  int _currentFileSize = 0;
  String _currentDate = '';
  int _currentSequence = 0;
  final List<String> _buffer = [];
  String? _logDirPath;

  FileLogOutput({
    this.basePath,
    this.maxFileSize = LogConfig.maxFileSize,
    this.maxFiles = LogConfig.maxFiles,
    this.retentionDays = LogConfig.retentionDays,
    this.bufferSize = LogConfig.writeBufferSize,
  });

  Future<void> _pending = Future.value();

  /// Diagnostics are optional. The app must still open when storage is full,
  /// the path is blocked or the platform directory provider is unavailable.
  Future<void> initialize() async {
    try {
      _logDirPath =
          basePath ??
          path.join(
            (await getApplicationSupportDirectory()).path,
            LogConfig.logDirName,
            'private_v2',
          );
      await Directory(_logDirPath!).create(recursive: true);
      await _cleanOldLogs();
      await _openCurrentFile();
    } catch (_) {
      _disable();
    }
  }

  void _disable() {
    _currentFile = null;
    _logDirPath = null;
    _buffer.clear();
  }

  @override
  void output(OutputEvent event) {
    if (_logDirPath == null) return;
    _buffer.addAll(event.lines);
    if (_buffer.length >= bufferSize) unawaited(flush());
  }

  // Detach each batch before async I/O so writes cannot duplicate or clear
  // lines appended during rotation. A failed disk write only disables disk.
  Future<void> flush() {
    if (_buffer.isEmpty || _logDirPath == null) return _pending;
    final bytes = utf8.encode("${_buffer.join('\n')}\n");
    _buffer.clear();
    return _pending = _pending.then((_) async {
      if (_logDirPath == null) return;
      try {
        final today = _getDateString();
        if (today != _currentDate) await _switchToDate(today);
        if (_currentFileSize > 0 &&
            _currentFileSize + bytes.length > maxFileSize) {
          await _rotateFile(today);
        }
        await _currentFile!.writeAsBytes(bytes, mode: FileMode.append);
        _currentFileSize += bytes.length;
      } catch (_) {
        _disable();
      }
    });
  }

  /// 获取当前日期字符串
  String _getDateString() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /// 获取日志文件路径
  String _getLogFilePath(String dateStr, int sequence) {
    final suffix = sequence == 0 ? '' : '_$sequence';
    return path.join(
      _logDirPath!,
      '${LogConfig.logFilePrefix}$dateStr$suffix${LogConfig.logFileExtension}',
    );
  }

  /// 打开当前日志文件
  Future<void> _openCurrentFile() async {
    final today = _getDateString();
    _currentDate = today;
    _currentSequence = await _latestSequenceForDate(today);
    final filePath = _getLogFilePath(today, _currentSequence);

    _currentFile = File(filePath);
    if (await _currentFile!.exists()) {
      _currentFileSize = await _currentFile!.length();
    } else {
      await _currentFile!.create();
      _currentFileSize = 0;
    }
  }

  /// 轮转日志文件
  Future<void> _rotateFile(String newDate) async {
    // 切换到下一个文件，调用方负责在切换后写入当前缓冲。
    _currentFile = null;
    _currentFileSize = 0;
    _currentDate = newDate;
    _currentSequence = await _nextSequenceForDate(newDate);

    // 打开新文件
    final filePath = _getLogFilePath(newDate, _currentSequence);
    _currentFile = File(filePath);
    await _currentFile!.create(recursive: true);

    // 检查文件数量限制
    await _enforceMaxFiles();
  }

  Future<void> _switchToDate(String newDate) async {
    _currentFile = null;
    _currentFileSize = 0;
    _currentDate = newDate;
    _currentSequence = 0;
    final filePath = _getLogFilePath(newDate, _currentSequence);
    _currentFile = File(filePath);
    if (await _currentFile!.exists()) {
      _currentFileSize = await _currentFile!.length();
    } else {
      await _currentFile!.create(recursive: true);
    }
    await _enforceMaxFiles();
  }

  /// 清理过期日志
  Future<void> _cleanOldLogs() async {
    final logDir = Directory(_logDirPath!);
    if (!await logDir.exists()) return;

    final cutoffDate = DateTime.now().subtract(Duration(days: retentionDays));
    final files = await logDir.list().toList();

    for (final file in files) {
      if (file is File) {
        final fileName = path.basename(file.path);
        if (fileName.startsWith(LogConfig.logFilePrefix) &&
            fileName.endsWith(LogConfig.logFileExtension)) {
          // 解析日期
          final dateStr = fileName.substring(
            LogConfig.logFilePrefix.length,
            fileName.length - LogConfig.logFileExtension.length,
          );
          try {
            final fileDate = DateTime.parse(_datePartFromLogFileName(dateStr));
            if (fileDate.isBefore(cutoffDate)) {
              await file.delete();
            }
          } catch (_) {
            // 无法解析日期的文件，跳过
          }
        }
      }
    }
  }

  /// 强制文件数量限制
  Future<void> _enforceMaxFiles() async {
    final logDir = Directory(_logDirPath!);
    if (!await logDir.exists()) return;

    final files = await logDir
        .list()
        .where(
          (f) =>
              f is File &&
              path.basename(f.path).startsWith(LogConfig.logFilePrefix),
        )
        .toList();

    if (files.length > maxFiles) {
      // 按修改时间排序，删除最旧的
      files.sort(
        (a, b) => a.statSync().modified.compareTo(b.statSync().modified),
      );

      final toDelete = files.length - maxFiles;
      for (var i = 0; i < toDelete; i++) {
        await files[i].delete();
      }
    }
  }

  /// 获取所有日志文件路径
  Future<List<String>> getLogFiles() async {
    if (_logDirPath == null) return [];
    final logDir = Directory(_logDirPath!);
    if (!await logDir.exists()) return [];

    final files = await logDir
        .list()
        .where(
          (f) =>
              f is File &&
              path.basename(f.path).startsWith(LogConfig.logFilePrefix),
        )
        .toList();

    return files.map((f) => f.path).toList();
  }

  /// 获取日志目录路径
  String? get logDirPath => _logDirPath;

  Future<int> _latestSequenceForDate(String dateStr) async {
    final logDir = Directory(_logDirPath!);
    if (!await logDir.exists()) return 0;
    var latest = 0;
    await for (final entity in logDir.list()) {
      if (entity is! File) continue;
      final sequence = _sequenceForLogFile(path.basename(entity.path), dateStr);
      if (sequence != null && sequence > latest) {
        latest = sequence;
      }
    }
    return latest;
  }

  Future<int> _nextSequenceForDate(String dateStr) async {
    return await _latestSequenceForDate(dateStr) + 1;
  }

  int? _sequenceForLogFile(String fileName, String dateStr) {
    final pattern = RegExp(
      '^${RegExp.escape(LogConfig.logFilePrefix)}'
      '${RegExp.escape(dateStr)}'
      r'(?:_(\d+))?'
      '${RegExp.escape(LogConfig.logFileExtension)}\$',
    );
    final match = pattern.firstMatch(fileName);
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '0');
  }

  String _datePartFromLogFileName(String dateStrWithOptionalSequence) {
    final underscoreIndex = dateStrWithOptionalSequence.indexOf('_');
    if (underscoreIndex < 0) return dateStrWithOptionalSequence;
    return dateStrWithOptionalSequence.substring(0, underscoreIndex);
  }
}

/// 内存输出器 - 用于导出日志
class MemoryLogOutput extends LogOutput {
  final List<String> _logs = [];
  static const int _maxLogs = 10000; // 最大内存日志条数

  @override
  void output(OutputEvent event) {
    for (final line in event.lines) {
      _logs.add(line);
    }

    // 限制内存大小
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
  }

  /// 获取所有内存日志
  List<String> getLogs() => List.unmodifiable(_logs);

  /// 清空内存日志
  void clear() => _logs.clear();
}

/// 统一日志服务
class LogService {
  static final LogService _instance = LogService._internal();
  factory LogService() => _instance;
  LogService._internal();

  /// MethodChannel用于接收Android原生层日志
  static const MethodChannel _channel = MethodChannel(
    'com.acautomaton.receipt.tamer/log',
  );

  late final Logger _logger;
  late final FileLogOutput _fileOutput;
  late final MemoryLogOutput _memoryOutput;
  bool _initialized = false;

  /// 是否已初始化
  bool get isInitialized => _initialized;

  /// 初始化日志服务
  Future<void> initialize() async {
    if (_initialized) return;

    // 创建输出器
    _fileOutput = FileLogOutput();
    await _fileOutput.initialize();

    _memoryOutput = MemoryLogOutput();

    // 配置Logger
    _logger = Logger(
      filter: kDebugMode ? DevelopmentFilter() : ProductionFilter(),
      printer: AppLogPrinter(),
      output: MultiOutput([
        if (kDebugMode) ConsoleOutput(),
        _fileOutput,
        _memoryOutput,
      ]),
    );

    // 设置MethodChannel处理器，接收Android层日志
    _channel.setMethodCallHandler(_handleMethodCall);

    _initialized = true;
    i(LogConfig.moduleApp, 'LogService 初始化完成');
  }

  /// 处理来自Android原生层的MethodChannel调用
  Future<dynamic> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'writeLog':
        final args = call.arguments as Map<dynamic, dynamic>;
        final level = args['level'] as String?;
        final module = args['module'] as String?;
        final message = args['message'] as String?;
        final error = args['error'] as String?;
        final stackTrace = args['stackTrace'] as String?;

        if (module != null && message != null) {
          _writeNativeLog(level ?? 'I', module, message, error, stackTrace);
        }
        break;
    }
  }

  /// 写入来自Android原生层的日志
  void _writeNativeLog(
    String level,
    String module,
    String message,
    String? error,
    String? stackTrace,
  ) {
    final formattedMessage = error != null
        ? '$message | Error: $error'
        : message;
    final fullMessage = stackTrace != null
        ? '$formattedMessage\n$stackTrace'
        : formattedMessage;

    switch (level.toUpperCase()) {
      case 'D':
        _logger.d('[$module] $fullMessage');
        break;
      case 'I':
        _logger.i('[$module] $fullMessage');
        break;
      case 'W':
        _logger.w('[$module] $fullMessage');
        break;
      case 'E':
        _logger.e('[$module] $fullMessage');
        break;
      default:
        _logger.i('[$module] $fullMessage');
    }
  }

  /// 刷新日志缓冲区
  Future<void> flush() async {
    if (!_initialized) return;
    await _fileOutput.flush();
  }

  /// DEBUG级别日志
  void d(String module, String message) {
    if (!_initialized) return;
    _logger.d('[$module] $message');
  }

  /// INFO级别日志
  void i(String module, String message) {
    if (!_initialized) return;
    _logger.i('[$module] $message');
  }

  /// WARN级别日志
  void w(String module, String message) {
    if (!_initialized) return;
    _logger.w('[$module] $message');
  }

  /// ERROR级别日志
  void e(
    String module,
    String message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!_initialized) return;
    _logger.e('[$module] $message', error: error, stackTrace: stackTrace);
  }

  /// 诊断日志（DEBUG级别，带DIAG标签）
  void diag(String module, String metric, dynamic value) {
    if (!_initialized) return;
    _logger.d('[$module] [DIAG] $metric: $value');
  }

  /// 批量诊断日志
  void diagBatch(String module, Map<String, dynamic> metrics) {
    for (final entry in metrics.entries) {
      diag(module, entry.key, entry.value);
    }
  }

  /// 导出日志到Download目录
  Future<String?> exportLogs() async {
    if (!_initialized) return null;

    try {
      i(LogConfig.moduleApp, '开始导出日志');

      // 刷新文件缓冲
      await _fileOutput.flush();

      // 收集日志文件
      final logFiles = await _fileOutput.getLogFiles();

      // 生成系统信息
      final systemInfo = await _generateSystemInfo();

      // 创建ZIP文件
      final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final zipFileName = '${LogConfig.exportFilePrefix}$timestamp.zip';

      // 创建临时ZIP文件
      final tempDir = await getTemporaryDirectory();
      final zipPath = path.join(tempDir.path, zipFileName);

      // 创建ZIP归档
      final archive = Archive();

      // 添加日志文件
      for (final logFilePath in logFiles) {
        final file = File(logFilePath);
        if (await file.exists()) {
          final content = await file.readAsBytes();
          final fileName = path.basename(logFilePath);
          archive.addFile(ArchiveFile(fileName, content.length, content));
        }
      }

      // 添加系统信息文件
      if (logFiles.isEmpty) {
        final bytes = utf8.encode(_memoryOutput.getLogs().join('\n'));
        archive.addFile(ArchiveFile('session.log', bytes.length, bytes));
      }
      final systemInfoBytes = utf8.encode(systemInfo);
      archive.addFile(
        ArchiveFile(
          'system_info.json',
          systemInfoBytes.length,
          systemInfoBytes,
        ),
      );

      // 编码ZIP
      final zipData = ZipEncoder().encode(archive);

      // 保存到Download目录
      final fileService = FileService();
      final savedPath = await fileService.saveToDownloadDirectory(
        fileName: zipFileName,
        bytes: zipData,
        subDir: LogConfig.logDirName,
      );

      if (savedPath != null) {
        i(LogConfig.moduleApp, '日志已导出: $savedPath');
      }

      return savedPath;
    } catch (ex, stackTrace) {
      e(LogConfig.moduleApp, '导出日志失败', ex, stackTrace);
      return null;
    }
  }

  /// 生成系统信息JSON
  Future<String> _generateSystemInfo() async {
    final info = <String, dynamic>{
      'export_time': DateTime.now().toIso8601String(),
      'platform': Platform.operatingSystem,
      'platform_version': Platform.operatingSystemVersion,
      'dart_version': Platform.version,
      'is_release': kReleaseMode,
      'is_debug': kDebugMode,
    };

    return const JsonEncoder.withIndent('  ').convert(info);
  }

  /// 清除所有日志文件
  Future<bool> clearLogs() async {
    if (!_initialized) return false;

    try {
      await _fileOutput.flush();

      _memoryOutput.clear();
      final directory = _fileOutput.logDirPath;
      if (directory == null) return true;
      final logDir = Directory(directory);
      if (await logDir.exists()) {
        await logDir.delete(recursive: true);
        await logDir.create(recursive: true);
      }

      i(LogConfig.moduleApp, '所有日志已清除');
      return true;
    } catch (ex, stackTrace) {
      e(LogConfig.moduleApp, '清除日志失败', ex, stackTrace);
      return false;
    }
  }
}

/// 导出全局日志服务实例
final logService = LogService();
