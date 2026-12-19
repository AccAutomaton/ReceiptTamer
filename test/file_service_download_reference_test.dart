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
      await tester.pumpWidget(
        const MaterialApp(home: SavedFilesScreen(initialSubDir: 'materials')),
      );
      await tester.pumpAndSettle();
      expect(find.text('2.0 KB · 2026/07/29 08:05'), findsOneWidget);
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
