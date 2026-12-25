import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:receipt_tamer/core/services/log_service.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('receipt_logs_');
  });
  tearDown(() => root.delete(recursive: true));

  test('诊断输出不包含店铺、票号、密钥、异常正文和路径', () {
    final printer = AppLogPrinter();
    final lines = printer.log(
      LogEvent(
        Level.error,
        '[DB] 订单已插入: shop="保密餐厅", invoiceNum=123456789, amount=42.69',
        error: const FileSystemException('credential', '/private'),
        stackTrace: StackTrace.fromString('secret stack'),
      ),
    );
    expect(lines.single, endsWith('[DB] 订单已插入 (文件系统)'));
    final unknown = printer.log(LogEvent(Level.info, '[LLM] sk-private-key'));
    expect(unknown.single, endsWith('[LLM] 模块事件'));
    final duration = printer.log(
      LogEvent(Level.info, '[OCR] [DIAG] decode_ms: 320'),
    );
    expect(duration.single, endsWith('[DIAG] [OCR] decode_ms: 320'));
  });

  test('日志目录不可创建或后续被移除时不阻塞启动和业务', () async {
    final bad = File('${root.path}/blocked')..createSync();
    final disk = FileLogOutput(basePath: bad.path);
    await disk.initialize();
    expect(disk.logDirPath, isNull);
    expect(await disk.getLogFiles(), isEmpty);
    final path = '${root.path}/valid';
    final output = FileLogOutput(basePath: path, bufferSize: 1);
    await output.initialize();
    await Directory(path).delete(recursive: true);
    output.output(OutputEvent(LogEvent(Level.info, 'event'), ['event']));
    await output.flush();
    expect(output.logDirPath, isNull);
  });

  test('并发刷盘不重复写入，按 UTF-8 字节轮转', () async {
    final output = FileLogOutput(
      basePath: root.path,
      maxFileSize: 8,
      bufferSize: 1,
    );
    await output.initialize();
    for (final text in ['订单', '发票', '完成']) {
      output.output(OutputEvent(LogEvent(Level.info, text), [text]));
    }
    await output.flush();
    final paths = await output.getLogFiles();
    expect(paths, hasLength(3));
    expect(
      paths.map((p) => File(p).readAsStringSync().trim()),
      unorderedEquals(['订单', '发票', '完成']),
    );
  });
}
