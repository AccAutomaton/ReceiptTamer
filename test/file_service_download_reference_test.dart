import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/data/services/file_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.acautomaton.receipt.tamer/storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('大字号归档区分同名副本，展开后可查看原始文件名和完整路径', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.textScaleFactorTestValue = 1.85;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const dir = '/storage/emulated/0/Download/ReceiptTamer/materials/20261220';
    const names = ['用餐明细_20261220_0310.xlsx', '用餐明细_20261220_0310 (1).xlsx'];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDownloadDirectoryPath') return dir;
      if (call.method == 'listSubDirectories') return [];
      return [
        for (final (index, name) in names.indexed)
          {
            'name': name,
            'path': '$dir/$name',
            'uri': 'content://downloads/$index',
            'size': 2048,
            'date': DateTime(2026, 12, 20, 3, 10).millisecondsSinceEpoch,
          },
      ];
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: SavedFilesScreen(initialSubDir: 'materials/20261220'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('用餐明细'), findsOneWidget);
    expect(find.text('用餐明细 (1)'), findsOneWidget);
    await tester.tap(find.text('文件详情'));
    await tester.pumpAndSettle();
    expect(find.text(dir), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && w.data?.replaceAll('\u200B', '') == names.first,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('快捷导出与完整报销显示同类材料名，展开保留带秒文件名和副本号', (tester) async {
    const names = [
      '用餐证明_2026-12-20 13_54_31.pdf',
      '发票_2026-12-20 13:54:31 (1).pdf',
      '发票_20261220_1354.pdf',
      '发票_合同附件.pdf',
    ];
    const dir = '/Download/ReceiptTamer/materials/20261220';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDownloadDirectoryPath') return dir;
      if (call.method == 'listSubDirectories') return [];
      return [
        for (final (index, name) in names.indexed)
          {
            'name': name,
            'path': '$dir/$name',
            'uri': 'content://downloads/$index',
            'size': 2048,
            'date': DateTime(2026, 12, 20, 13, 54, 31).millisecondsSinceEpoch,
          },
      ];
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: SavedFilesScreen(initialSubDir: 'materials/20261220'),
      ),
    );
    await tester.pumpAndSettle();
    Finder original(String name) => find.byWidgetPredicate(
      (w) => w is Text && w.data?.replaceAll('\u200B', '') == name,
    );
    expect(find.text('用餐证明'), findsOneWidget);
    expect(find.text('发票 (1)'), findsOneWidget);
    expect(find.text('发票'), findsOneWidget);
    expect(find.textContaining('13:54:31'), findsNWidgets(4));
    expect(original(names.last), findsOneWidget);
    await tester.tap(find.text('文件详情'));
    await tester.pumpAndSettle();
    for (final name in names) {
      expect(original(name), findsOneWidget);
    }
  });

  testWidgets('unreadable directories allow retry and do not look empty', (
    tester,
  ) async {
    var offline = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDownloadDirectoryPath') return '/Download';
      if (call.method == 'listFilesInDirectory' && offline) {
        throw PlatformException(code: 'READ_DIRECTORY_FAILED');
      }
      return [];
    });
    await tester.pumpWidget(const MaterialApp(home: SavedFilesScreen()));
    await tester.pumpAndSettle();
    expect(find.text('暂无文件'), findsNothing);
    expect(find.text('无法读取目录'), findsOneWidget);
    offline = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无文件'), findsOneWidget);
    expect(find.text('无法读取目录'), findsNothing);
  });

  testWidgets(
    'export browser keeps opening the original separate from sharing its URI',
    (tester) async {
      const name = '用餐证明（2026年7月）.pdf';
      const uri = 'content://downloads/54';
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'listSubDirectories':
            return [];
          case 'listFilesInDirectory':
            return [
              {
                'name': name,
                'path': '/Download/$name',
                'uri': uri,
                'size': 2048,
                'date': DateTime(2026, 7, 29, 8, 5).millisecondsSinceEpoch,
              },
            ];
          case 'getDownloadDirectoryPath':
            return '/Download';
          case 'openDownloadedFile':
          case 'shareFile':
            calls.add(call);
            return true;
          default:
            throw UnsupportedError(call.method);
        }
      });
      await tester.pumpWidget(const MaterialApp(home: SavedFilesScreen()));
      await tester.pumpAndSettle();
      expect(find.text('2.0 KB · 2026/07/29 08:05:00'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'openDownloadedFile');
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is HyperIconAction && w.tooltip == '分享',
        ),
      );
      await tester.pumpAndSettle();
      expect(calls.map((c) => c.method), ['openDownloadedFile', 'shareFile']);
      for (final call in calls) {
        expect(call.arguments['fileUri'], uri);
        expect(call.arguments['fileName'], name);
        expect(call.arguments['mimeType'], 'application/pdf');
      }
    },
  );

  test('copy result requires and preserves a shareable URI', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'copyToDownloadDirectory');
      return {
        'success': true,
        'path': '/Download/ReceiptTamer/materials/report.pdf',
        'uri': 'content://downloads/42',
        'fileName': 'report.pdf',
      };
    });

    final result = await FileService().copyToDownloadDirectoryReference(
      '/cache/report.pdf',
      subDir: 'materials/20260723',
    );

    expect(result?.path, contains('report.pdf'));
    expect(result?.uri, 'content://downloads/42');
    expect(result?.name, 'report.pdf');
  });

  test('copy result rejects a success response without URI', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      return {
        'success': true,
        'path': '/Download/ReceiptTamer/materials/report.pdf',
        'fileName': 'report.pdf',
      };
    });

    final result = await FileService().copyToDownloadDirectoryReference(
      '/cache/report.pdf',
    );

    expect(result, isNull);
  });

  test('shareFiles sends every URI in one platform call', () async {
    late MethodCall recorded;
    messenger.setMockMethodCallHandler(channel, (call) async {
      recorded = call;
      return true;
    });

    final success = await FileService().shareFiles(const [
      DownloadedFileReference(
        path: '/downloads/a.pdf',
        uri: 'content://downloads/a',
        name: 'a.pdf',
      ),
      DownloadedFileReference(
        path: '/downloads/b.xlsx',
        uri: 'content://downloads/b',
        name: 'b.xlsx',
      ),
    ]);

    expect(success, isTrue);
    expect(recorded.method, 'shareFiles');
    expect(recorded.arguments['fileUris'], [
      'content://downloads/a',
      'content://downloads/b',
    ]);
  });

  test('openDownloadedFile uses the durable content URI', () async {
    late MethodCall recorded;
    messenger.setMockMethodCallHandler(channel, (call) async {
      recorded = call;
      return true;
    });

    final success = await FileService().openDownloadedFile(
      const DownloadedFileReference(
        path: '/downloads/report.pdf',
        uri: 'content://downloads/report',
        name: 'report.pdf',
      ),
    );

    expect(success, isTrue);
    expect(recorded.method, 'openDownloadedFile');
    expect(recorded.arguments['fileUri'], 'content://downloads/report');
    expect(recorded.arguments['mimeType'], 'application/pdf');
  });
}
