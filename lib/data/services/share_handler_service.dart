import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path_util;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/log_service.dart';
import '../../core/services/log_config.dart';

enum SharedMediaType { image, file }

class SharedMediaItem {
  final String path;
  final SharedMediaType type;

  final bool _managed;
  const SharedMediaItem({required this.path, required this.type})
    : _managed = false;
  SharedMediaItem._fromInbox(this.path)
    : _managed = true,
      type = path.toLowerCase().endsWith('.pdf')
          ? SharedMediaType.file
          : SharedMediaType.image;

  bool get isImage => type == SharedMediaType.image;
  bool get isPdf =>
      type == SharedMediaType.file && path.toLowerCase().endsWith('.pdf');

  // Native staging uses the content digest as the parent directory. Never
  // infer a digest from an ordinary file path supplied by an editor.
  String? get contentHash {
    if (!_managed) return null;
    final folder = path_util.basename(path_util.dirname(path));
    return RegExp(r'^[a-f0-9]{64}$').hasMatch(folder) ? folder : null;
  }
}

/// One-shot handoff to the cached assistant tab. Until that tab is first
/// mounted, multiple shares accumulate in order. No paths enter route state.
class AssistantShareQueue extends ChangeNotifier {
  final _waiting = <SharedMediaItem>{};

  void add(Iterable<SharedMediaItem> items) {
    _waiting.addAll(items);
    if (_waiting.isNotEmpty) notifyListeners();
  }

  List<SharedMediaItem> take() {
    final result = _waiting.toList();
    _waiting.clear();
    return result;
  }
}

/// Service for handling shared content from other apps
class ShareHandlerService {
  static final ShareHandlerService _instance = ShareHandlerService._internal();
  factory ShareHandlerService() => _instance;
  ShareHandlerService._internal();

  /// Stream of shared media events
  final ValueNotifier<List<SharedMediaItem>?> sharedMediaNotifier =
      ValueNotifier(null);
  final assistantShares = AssistantShareQueue();
  static const _assistantKey = 'share_to_assistant';
  final _preferAssistant = ValueNotifier(false);
  ValueListenable<bool> get preferAssistant => _preferAssistant;

  Future<bool> setPreferAssistant(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_assistantKey, value)) return false;
      _preferAssistant.value = value;
      return true;
    } catch (_) {
      logService.w(LogConfig.moduleShare, '分享默认方式保存失败');
      return false;
    }
  }

  static const _inbox = MethodChannel('com.acautomaton.receipt.tamer/inbox');

  /// Restoring deferred files must not interrupt a normal launch.
  Future<void> initialize({
    required void Function(List<SharedMediaItem> received, int failed)
    onIncoming,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _preferAssistant.value = prefs.getBool(_assistantKey) ?? false;
    } catch (_) {
      _preferAssistant.value = false;
      logService.w(LogConfig.moduleShare, '分享默认方式读取失败');
    }
    void receive(Object? data) {
      if (data is! Map) return;
      final paths = data['paths'];
      if (paths is List) {
        enqueueSharedMedia(
          paths
              .whereType<String>()
              .where((path) => path.isNotEmpty)
              .map(SharedMediaItem._fromInbox),
        );
      }
      // 'open' also restores deferred files. Only paths explicitly included
      // in the live share event may be sent to the composer automatically.
      final byPath = {
        for (final item in pendingSharedMedia ?? const <SharedMediaItem>[])
          item.path: item,
      };
      final incoming = [
        for (final path in (data['incomingPaths'] as List? ?? const []).toSet())
          ?byPath[path],
      ];
      final failed = data['failed'] as int? ?? 0;
      if (incoming.isNotEmpty || failed > 0) {
        logService.i(
          LogConfig.moduleShare,
          '接收分享 ${incoming.length} 项，跳过 $failed 项',
        );
        onIncoming(incoming, failed);
      }
    }

    _inbox.setMethodCallHandler((call) async {
      if (call.method == 'received') receive(call.arguments);
    });
    receive(await _inbox.invokeMethod<Object?>('open'));
  }

  void detach() => _inbox.setMethodCallHandler(null);

  /// Append newly shared files without overwriting an existing deferred queue.
  ///
  /// Exact path/type duplicates are ignored while the original queue order is
  /// preserved.
  void enqueueSharedMedia(Iterable<SharedMediaItem> items) {
    final merged = <SharedMediaItem>[];
    final seen = <(SharedMediaType, String)>{};

    for (final item in [...?sharedMediaNotifier.value, ...items]) {
      if (seen.add((item.type, item.path))) {
        merged.add(item);
      }
    }

    sharedMediaNotifier.value = merged.isEmpty ? null : merged;
  }

  /// Only consume the items that were visible when the user confirmed.
  Future<bool> removeItems(Iterable<SharedMediaItem> items) async {
    final selected = items.toSet();
    final managed = [
      for (final item in selected)
        if (item._managed) item.path,
    ];
    if (managed.isNotEmpty) {
      try {
        final deleted =
            (await _inbox.invokeListMethod<String>(
              'remove',
              managed,
            ))?.toSet() ??
            <String>{};
        selected.removeWhere(
          (item) => item._managed && !deleted.contains(item.path),
        );
      } on PlatformException {
        logService.w(LogConfig.moduleShare, '待办文件清理失败');
        return false;
      } on MissingPluginException {
        return false;
      }
    }
    final remaining = sharedMediaNotifier.value
        ?.where((item) => !selected.contains(item))
        .toList();
    sharedMediaNotifier.value = remaining == null || remaining.isEmpty
        ? null
        : remaining;
    assistantShares._waiting.removeAll(selected);
    return selected.length == items.length;
  }

  Future<bool> completePendingSharedMedia(String path) => removeItems(
    pendingSharedMedia?.where((item) => item.path == path).toList() ?? const [],
  );

  /// Check if there are pending shared files
  bool get hasPendingSharedMedia =>
      sharedMediaNotifier.value?.isNotEmpty ?? false;

  /// Get pending shared media items
  List<SharedMediaItem>? get pendingSharedMedia => sharedMediaNotifier.value;

  Future<bool> clearPendingSharedMedia() =>
      removeItems(pendingSharedMedia ?? const []);
}
