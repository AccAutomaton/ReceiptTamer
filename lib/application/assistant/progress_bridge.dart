import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Best-effort status UI. Ledger work must not depend on Android granting
/// notification permission or promoting an ongoing notification.
class ProgressBridge {
  ProgressBridge._();
  static final instance = ProgressBridge._();
  static const _channel = MethodChannel(
    'com.acautomaton.receipt.tamer/progress',
  );

  bool get _available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<T?> _send<T>(String method, [Object? arguments]) async {
    if (!_available) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> permission({bool request = false}) async =>
      await _send<bool>('permission', {'request': request}) ?? false;

  Future<bool> openSettings() async =>
      await _send<bool>('openSettings') ?? false;

  Future<void> publish({
    required String id,
    required int generation,
    required int sequence,
    required String phase,
    required int done,
    required int total,
    bool fileWork = false,
    bool promote = false,
  }) => _send<void>('publish', {
    'id': id,
    'generation': generation,
    'sequence': sequence,
    'phase': phase,
    'done': done,
    'total': total,
    'fileWork': fileWork,
    'promote': promote,
  });

  Future<void> dismiss(String id, int generation) =>
      _send<void>('dismiss', {'id': id, 'generation': generation});

  Future<void> clear() => _send<void>('clear');

  Future<void> listen(
    void Function(String id, int generation, String action) callback,
  ) async {
    if (!_available) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'action') return;
      if (call.arguments case {
        'id': final String id,
        'generation': final int generation,
        'action': final String action,
      } when action == 'stop' || action == 'open') {
        callback(id, generation, action);
      }
    });
    await _send<void>('listen');
  }
}
