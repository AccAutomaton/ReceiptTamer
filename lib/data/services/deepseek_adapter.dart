import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/llm_backend.dart';
import 'ai_use_disclosure_service.dart';

part 'deepseek_account.dart';
part 'deepseek_usage.dart';

class DeepSeekException implements Exception {
  const DeepSeekException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Both recognition and chat use this boundary. account() is always local.
class DeepSeekAdapter extends ChangeNotifier {
  static final instance = DeepSeekAdapter();
  static const host = 'api.deepseek.com';
  static const modelId = 'deepseek-flash';
  static const keyUrl = 'https://platform.deepseek.com/api_keys';
  static const _changed = DeepSeekException('连接已变更，请重新确认');
  static const _offline = DeepSeekException('暂时无法连接 DeepSeek，请检查网络后再试');
  static const _invalid = DeepSeekException('DeepSeek 返回的数据不完整，请稍后重试');
  static const _storage = DeepSeekException('无法读写设备安全存储，请稍后重试');
  static const _funds = DeepSeekException('DeepSeek 余额不足，请前往开放平台充值');
  static const _cancelled = DeepSeekException('已停止请求，已发出的内容可能产生费用');

  final DeepSeekVault _vault;
  final http.Client Function() _client;
  final DateTime Function() _clock;
  Future<void>? _pending;
  int _intent = 0;

  DeepSeekAdapter({
    DeepSeekVault? vault,
    http.Client Function()? clientFactory,
    DateTime Function()? clock,
  }) : _vault = vault ?? const DeepSeekVault(),
       _client = clientFactory ?? http.Client.new,
       _clock = clock ?? DateTime.now;

  // Serialize local read-modify-write operations only. Disconnect must not wait
  // for an outstanding network request. A late response belongs to its old ID.
  Future<T> _local<T>(Future<T> Function(_AccountStore store) action) async {
    final previous = _pending;
    final done = Completer<void>();
    _pending = done.future;
    if (previous != null) await previous;
    try {
      final prefs = await SharedPreferences.getInstance();
      return await action(await _AccountStore.load(_vault, prefs));
    } on DeepSeekException {
      rethrow;
    } catch (_) {
      throw _storage;
    } finally {
      if (_pending == done.future) _pending = null;
      done.complete();
    }
  }

  Future<DeepSeekAccount> account() =>
      _local((store) async => store.view(_clock()));

  Future<DeepSeekAccount> connect(String key) =>
      _connect(key.trim(), ++_intent);

  Future<DeepSeekAccount> connectLegacy() async {
    final intent = ++_intent;
    final key = await _local((store) async => store.reusableKey);
    if (key == null) throw const DeepSeekException('没有可复用的 DeepSeek 密钥');
    return _connect(key, intent);
  }

  Future<DeepSeekAccount> refresh() async {
    final intent = ++_intent;
    final key = await _local((store) async => store.key);
    if (key == null) throw _changed;
    return _connect(key, intent, refresh: true);
  }

  Future<DeepSeekAccount> _connect(
    String key,
    int intent, {
    bool refresh = false,
  }) async {
    if (!RegExp(r'^[\x21-\x7e]{1,512}$').hasMatch(key)) {
      throw const DeepSeekException('请填写有效的 API Key');
    }
    if (intent != _intent) throw _changed;
    final balance = await _request(key, '/user/balance');
    if (balance['is_available'] is! bool) throw _invalid;
    final available = balance['is_available'] as bool;
    if (!available && !refresh) throw _funds;
    final balances = DeepSeekBalance._parse(balance['balance_infos']);
    if (intent != _intent) throw _changed;
    final models = (await _request(key, '/models'))['data'];
    if (models is! List) throw _invalid;
    final model = models
        .whereType<Map>()
        .where((m) => m['id'] == modelId)
        .firstOrNull;
    if (model == null) throw const DeepSeekException('当前密钥无法使用 deepseek-flash');
    final inputs = model['input_modalities'];
    final result = await _local((store) async {
      if (intent != _intent) throw _changed;
      await store.activate(
        key,
        balances,
        available,
        inputs is! List || inputs.contains('image'),
        _clock(),
      );
      return store.view(_clock());
    });
    notifyListeners();
    return result;
  }

  Future<DeepSeekAccount> disconnect() => _clear(legacy: false);
  Future<DeepSeekAccount> removeLegacy() => _clear(legacy: true);

  Future<DeepSeekAccount> _clear({required bool legacy}) async {
    ++_intent;
    final account = await _local((store) async {
      await store.clear(legacy: legacy);
      return store.view(_clock());
    });
    notifyListeners();
    return account;
  }

  Future<String> chat({
    required String connectionId,
    required List<Map<String, String>> messages,
    required bool consented,
    Future<void>? cancelSignal,
  }) async {
    if (!consented) throw const DeepSeekException('尚未确认发送对话内容');
    if (messages.isEmpty ||
        messages.any(
          (m) =>
              !const {'system', 'user', 'assistant'}.contains(m['role']) ||
              (m['content'] ?? '').trim().isEmpty,
        )) {
      throw const DeepSeekException('请检查要发送的消息');
    }
    return _complete(
      connectionId,
      [
        for (final m in messages) {'role': m['role'], 'content': m['content']},
      ],
      _Task.chat,
      cancelSignal: cancelSignal,
    );
  }

  Future<String> recognize({
    required String connectionId,
    required LlmRequest request,
  }) => _recognize(connectionId, request, once: false);

  /// One attachment from a confirmed assistant batch. This does not enable
  /// cloud recognition for forms or persist a grant for future attachments.
  Future<String> recognizeOnce({
    required String connectionId,
    required LlmRequest request,
    required bool consented,
    Future<void>? cancelSignal,
  }) async {
    if (!consented) throw const DeepSeekException('尚未确认发送这批单据');
    return _recognize(
      connectionId,
      request,
      once: true,
      cancelSignal: cancelSignal,
    );
  }

  Future<String> _recognize(
    String connectionId,
    LlmRequest request, {
    required bool once,
    Future<void>? cancelSignal,
  }) async {
    final image = request.imageBytes;
    final mime = request.mimeType;
    if (image != null &&
        !const {'image/png', 'image/jpeg', 'image/webp'}.contains(mime)) {
      throw const DeepSeekException('不支持这种图片格式');
    }
    final encoded = image == null ? null : base64Encode(image);
    final content = image == null
        ? request.prompt
        : [
            {'type': 'text', 'text': request.prompt},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:$mime;base64,$encoded'},
            },
          ];
    return _complete(
      connectionId,
      [
        {'role': 'user', 'content': content},
      ],
      _Task.recognition,
      image: image != null,
      once: once,
      cancelSignal: cancelSignal,
    );
  }

  Future<String> _complete(
    String id,
    List<Map<String, Object?>> messages,
    _Task task, {
    bool image = false,
    bool once = false,
    Future<void>? cancelSignal,
  }) async {
    final message = await _turn(
      id,
      messages,
      task,
      image: image,
      once: once,
      cancelSignal: cancelSignal,
    );
    return message['content'] as String;
  }

  /// Non-streaming agent transport. Only the application supplies function
  /// schemas; neither the model nor a tool can supply HTTP options or a key.
  Future<Map<String, dynamic>> readTurn({
    required String connectionId,
    required List<Map<String, Object?>> messages,
    required List<Map<String, dynamic>> functions,
    required bool consented,
    required Future<void> cancelSignal,
  }) async {
    if (!consented) throw const DeepSeekException('尚未授权本轮查询');
    return _turn(
      connectionId,
      messages,
      _Task.chat,
      functions: functions,
      cancelSignal: cancelSignal,
    );
  }

  Future<Map<String, dynamic>> _turn(
    String id,
    List<Map<String, Object?>> messages,
    _Task task, {
    bool image = false,
    bool once = false,
    List<Map<String, dynamic>>? functions,
    Future<void>? cancelSignal,
  }) async {
    final ticket = const Uuid().v4();
    var cancelled = false;
    unawaited(
      cancelSignal?.then((_) {
        cancelled = true;
      }),
    );
    final key = await _local((store) async {
      if (store.id != id || store.key == null) throw _changed;
      if (!store.available) throw _funds;
      // A key pasted into the composer or present in OCR output may only be
      // used as the Authorization header, never as a model input.
      if (_containsKey(messages, store.key!) ||
          _containsKey(functions, store.key!)) {
        throw const DeepSeekException('请从内容中移除 API Key 后再发送');
      }
      if (image && !store.supportsImages) {
        throw const DeepSeekException('当前连接不支持图片，请先在本机提取文字');
      }
      if (task == _Task.recognition && !once) {
        final consent = await AiUseDisclosureService().hasRecognitionConsent(
          id,
          image: image,
        );
        if (!consent || !store.recognitionAllowed(image)) {
          throw const DeepSeekException('请先选择并确认本次云端识别方式');
        }
      }
      if (cancelled) throw _cancelled;
      await _UsageLog(store.prefs, id).begin(ticket, task, _clock());
      return store.key!;
    });
    try {
      if (cancelled) {
        await _local((store) => _UsageLog(store.prefs, id).discard(ticket));
        throw _cancelled;
      }
      final response = await _request(
        key,
        '/chat/completions',
        body: {
          'model': modelId,
          'messages': messages,
          if (functions != null && functions.isNotEmpty)
            'tools': [
              for (final function in functions)
                {'type': 'function', 'function': function},
            ],
          'thinking': {'type': 'disabled'},
          'stream': false,
          'max_tokens': task == _Task.recognition ? 512 : 2048,
        },
        cancelSignal: cancelSignal,
      );
      await _local((store) async {
        await _UsageLog(store.prefs, id).finish(ticket, response['usage']);
        if (id != store.id) throw _changed;
      });
      if (cancelled) throw _cancelled;
      final choices = response['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) {
        throw _invalid;
      }
      final choice = choices.first as Map;
      final reason = choice['finish_reason'];
      final message = choice['message'];
      if (message is! Map || _containsKey(message, key)) throw _invalid;
      final calls = message['tool_calls'];
      if (reason == 'tool_calls' &&
          functions != null &&
          functions.isNotEmpty &&
          calls is List &&
          calls.isNotEmpty) {
        return {'content': message['content'], 'tool_calls': calls};
      }
      if ((reason != 'stop' && (functions != null || reason != null)) ||
          (calls != null && (calls is! List || calls.isNotEmpty))) {
        throw _invalid;
      }
      final text = message['content'];
      if (text is! String || text.trim().isEmpty) {
        throw _invalid;
      }
      return {'content': text};
    } finally {
      notifyListeners();
    }
  }

  static bool _containsKey(Object? value, String key) => switch (value) {
    String text => text.contains(key),
    Map map => map.values.any((v) => _containsKey(v, key)),
    Iterable list => list.any((v) => _containsKey(v, key)),
    _ => false,
  };

  Future<Map<String, dynamic>> _request(
    String key,
    String path, {
    Map<String, dynamic>? body,
    Future<void>? cancelSignal,
  }) async {
    final client = _client();
    try {
      final request =
          http.AbortableRequest(
              body == null ? 'GET' : 'POST',
              Uri.https(host, path),
              abortTrigger: cancelSignal,
            )
            ..followRedirects = false
            ..headers['Authorization'] = 'Bearer $key';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final future = client.send(request).then(http.Response.fromStream);
      final response = await Future.any([
        future,
        if (cancelSignal != null)
          cancelSignal.then<http.Response>((_) => throw _cancelled),
      ]).timeout(Duration(seconds: body == null ? 15 : 90));
      switch (response.statusCode) {
        case 200:
          break;
        case 401 || 403:
          throw const DeepSeekException('API Key 无效或无权访问');
        case 402:
          throw _funds;
        case 429:
          throw const DeepSeekException('请求过于频繁，请稍后重试');
        case >= 300 && < 400:
          throw const DeepSeekException('已拒绝 DeepSeek 接口重定向');
        default:
          throw const DeepSeekException('DeepSeek 请求失败，请稍后重试');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map<String, dynamic>) throw _invalid;
      return data;
    } on DeepSeekException {
      rethrow;
    } on http.RequestAbortedException {
      throw _cancelled;
    } on FormatException {
      throw _invalid;
    } catch (_) {
      // HTTP/codec exceptions can contain request paths and response bodies.
      throw _offline;
    } finally {
      client.close();
    }
  }
}
