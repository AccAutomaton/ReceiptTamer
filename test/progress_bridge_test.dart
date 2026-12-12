import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/progress_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.acautomaton.receipt.tamer/progress');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bridge = ProgressBridge.instance;
  const id = '3614dff4-0cba-4b8c-94de-30368f56835e';

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  Future<void> publish() => bridge.publish(
    id: id,
    generation: 3,
    sequence: 4,
    phase: 'reading',
    done: 1,
    total: 3,
    fileWork: true,
    promote: true,
  );

  test(
    'status carries counts only and posting never requests permission',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'permission' ? call.arguments['request'] : null;
      });
      await publish();
      expect(calls.single.method, 'publish');
      expect(calls.single.arguments, {
        'id': id,
        'generation': 3,
        'sequence': 4,
        'phase': 'reading',
        'done': 1,
        'total': 3,
        'fileWork': true,
        'promote': true,
      });
      expect(await bridge.permission(), isFalse);
      expect(await bridge.permission(request: true), isTrue);
      await bridge.dismiss(id, 3);
      await bridge.clear();
      expect(calls.map((c) => c.method), [
        'publish',
        'permission',
        'permission',
        'dismiss',
        'clear',
      ]);
    },
  );

  test(
    'cold start and later actions share one handler and reject unknown actions',
    () async {
      final events = <String>[];
      Future<void> action(String action) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('action', {'id': id, 'generation': 3, 'action': action}),
          ),
          (_) {},
        );
      }

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'listen') await action('open');
        return null;
      });
      await bridge.listen((key, generation, action) {
        expect((key, generation), (id, 3));
        events.add(action);
      });
      await action('write');
      await action('stop');
      expect(events, ['open', 'stop']);
    },
  );

  test(
    'desktop, absent plugin and denied platform calls leave work usable',
    () async {
      expect(await bridge.permission(), isFalse);
      await publish();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (debugDefaultTargetPlatformOverride != TargetPlatform.android) {
          fail('Desktop called Android');
        }
        throw PlatformException(code: 'disabled');
      });
      expect(await bridge.permission(request: true), isFalse);
      await bridge.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await bridge.permission(request: true), isFalse);
      await publish();
      await bridge.dismiss(id, 3);
      await bridge.clear();
    },
  );
}
