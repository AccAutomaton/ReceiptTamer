import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:receipt_tamer/application/assistant/progress_bridge.dart';
import 'package:uuid/uuid.dart';

/// On a dedicated Android test device, run with ASSISTANT_NOTIFICATION_ACTION
/// enabled to exercise an actual system permission, notification and stop tap.
/// This test never starts a model request or writes to the ledger.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const interactive = bool.fromEnvironment('ASSISTANT_NOTIFICATION_ACTION');
  testWidgets(
    '从系统进度通知停止文件任务，回调携带正确批次与代次',
    (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final bridge = ProgressBridge.instance;
      final id = const Uuid().v4();
      final stop = Completer<void>();
      await bridge.listen((task, generation, action) {
        if (task == id &&
            generation == 1 &&
            action == 'stop' &&
            !stop.isCompleted) {
          stop.complete();
        }
      });
      addTearDown(() => bridge.clear());
      expect(
        await bridge.permission(request: true),
        isTrue,
        reason: '请在专用设备允许通知',
      );
      Future<void> publish(int generation, int seq, String phase, int done) =>
          bridge.publish(
            id: id,
            generation: generation,
            sequence: seq,
            phase: phase,
            done: done,
            total: 5,
            fileWork: phase == 'reading',
            promote: phase == 'reading',
          );
      await publish(1, 1, 'reading', 0);
      await publish(1, 2, 'reading', 2);
      await publish(1, 1, 'reading', 1);
      await stop.future.timeout(const Duration(seconds: 100));
      await publish(1, 3, 'stopped', 2);
      await publish(2, 1, 'waiting', 5);
      await bridge.dismiss(id, 1);
      await bridge.dismiss(id, 2);
    },
    skip: !interactive,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
