import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:dio/dio.dart' as dio;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/llm_backend.dart';
import 'ai_use_disclosure_service.dart';

part 'deepseek_account.dart';
part 'deepseek_agent.dart';
part 'deepseek_stream.dart';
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
  static final _invalidName = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]',
  );
  static const keyUrl = 'https://platform.deepseek.com/api_keys';
  static const _changed = DeepSeekException('连接已变更，请重新确认');
  static const _offline = DeepSeekException('暂时无法连接模型服务，请检查网络后再试');
  static const _invalid = DeepSeekException('模型服务返回的数据不完整，请稍后重试');
  static const _models = DeepSeekException('无法验证模型，请确认接口根地址支持 GET /models');
  static const _storage = DeepSeekException('无法读写设备安全存储，请稍后重试');
  static const _funds = DeepSeekException('DeepSeek 余额不足，请前往开放平台充值');
  static const _cancelled = DeepSeekException('已停止请求，已发出的内容可能产生费用');
  static const blockedContent = DeepSeekException('请从内容中移除 API Key 后再发送');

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

  /// One connection, one turn. Callers can reject unsafe content before
  /// persisting it without obtaining credentials or rereading the vault.
  Future<void Function(Object?)> chatContentGuard(String id) =>
      _local((store) async {
        final key = store.key;
        if (store.id != id || key == null) throw _changed;
        return (value) {
          if (_containsKey(value, key)) throw blockedContent;
        };
      });

  Future<DeepSeekAccount> connect(String key) =>
      configure(const ModelProviderConfig(), key: key);

  /// Omitting a key only permits switching models on the exact stored API
  /// root. Neither a lookalike hostname nor another path on that hostname
  /// can inherit the active credential.
  Future<DeepSeekAccount> configure(
    ModelProviderConfig provider, {
    String? key,
  }) async {
    final intent = ++_intent;
    final selected = provider.validated();
    final secret =
        key?.trim() ??
        await _local<String>((store) async {
          if (store.id == null ||
              store.key == null ||
              !store.provider._sameEndpoint(selected)) {
            throw const DeepSeekException('请为此接口重新填写 API Key');
          }
          return store.key!;
        });
    return _connect(selected, secret, intent);
  }

  Future<DeepSeekAccount> connectLegacy() async {
    final intent = ++_intent;
    final key = await _local((store) async => store.reusableKey);
    if (key == null) throw const DeepSeekException('没有可复用的 DeepSeek 密钥');
    return _connect(const ModelProviderConfig(), key, intent);
  }

  Future<DeepSeekAccount> refresh() async {
    final intent = ++_intent;
    final (provider, key) = await _local((store) async {
      if (store.id == null || store.key == null) throw _changed;
      return (store.provider, store.key!);
    });
    return _connect(provider, key, intent, refresh: true);
  }

  Future<DeepSeekAccount> _connect(
    ModelProviderConfig provider,
    String key,
    int intent, {
    bool refresh = false,
  }) async {
    if (!RegExp(r'^[\x21-\x7e]{1,512}$').hasMatch(key)) {
      throw const DeepSeekException('请填写有效的 API Key');
    }
    if (provider.model.contains(key) || provider.endpoint.contains(key)) {
      throw const DeepSeekException('请从模型 ID 和接口地址中移除 API Key');
    }
    if (intent != _intent) throw _changed;
    var available = true;
    List<DeepSeekBalance> balances = const [];
    if (provider.isDeepSeek) {
      final balance = await _request(provider, key, '/user/balance');
      if (balance['is_available'] is! bool) throw _invalid;
      available = balance['is_available'] as bool;
      if (!available && !refresh) throw _funds;
      balances = DeepSeekBalance._parse(balance['balance_infos']);
      if (intent != _intent) throw _changed;
    }
    final models = (await _request(provider, key, '/models'))['data'];
    if (models is! List) throw _models;
    final ids = {provider.model};
    final names = <String, String>{};
    Map? selected;
    for (final item in models.whereType<Map>()) {
      final id = item['id'];
      if (id is! String ||
          !ModelProviderConfig._modelId.hasMatch(id) ||
          id.contains(key)) {
        continue;
      }
      if (id == provider.model) selected ??= item;
      if (ids.length >= 100 && !ids.contains(id)) continue;
      ids.add(id);
      final name = item['name'];
      if (name is String &&
          name.length <= 256 &&
          name.trim().isNotEmpty &&
          !name.contains(key) &&
          !_invalidName.hasMatch(name)) {
        names.putIfAbsent(id, () => name.trim());
      }
    }
    if (selected == null) throw const DeepSeekException('当前密钥的模型列表中没有这个模型 ID');
    final capacity =
        selected['context_length'] ??
        selected['max_context_tokens'] ??
        selected['max_model_len'];
    final inputs = selected['input_modalities'];
    // An explicit capability list takes precedence over the fallback for
    // compatible endpoints that do not publish input modalities.
    final supportsImages = inputs is List
        ? inputs.contains('image')
        : provider.isDeepSeek
        ? provider.model == modelId
        : inputs == null && provider.images;
    final result = await _local((store) async {
      if (intent != _intent) throw _changed;
      await store.activate(
        key,
        provider,
        ids.toList(growable: false),
        names,
        balances,
        available,
        supportsImages,
        capacity is int && capacity >= 2048 && capacity <= 10000000
            ? capacity
            : null,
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

  /// Consent for one assistant attachment does not authorize future uploads.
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
    final response = await _turn(
      id,
      {'messages': messages},
      task,
      image: image,
      once: once,
      cancelSignal: cancelSignal,
    );
    final choice = _checkedChoice(response, agent: false);
    return choice['message']['content'] as String;
  }

  /// The SDK handles messages, tools and decoding. Only this service resolves
  /// the saved credential and endpoint or submits billable HTTP requests.
  core.LLMClient agentClient(
    String id,
    ModelProviderConfig provider,
    Future<void> cancelSignal, {
    bool summary = false,
  }) => _openAIClient(
    provider,
    (body, emit) => sendAgentRequest(
      id,
      summary ? _receiptSummary(body) : body,
      cancelSignal,
      summary: summary,
      emit: emit,
    ),
  );

  @protected
  Future<Map<String, dynamic>> sendAgentRequest(
    String id,
    Map<String, dynamic> body,
    Future<void> cancelSignal, {
    bool summary = false,
    void Function(Map<String, dynamic>)? emit,
  }) => _turn(
    id,
    body,
    summary ? _Task.summary : _Task.chat,
    emit: emit,
    image: (body['messages'] as List).any((m) => m['content'] is List),
    cancelSignal: cancelSignal,
  );

  Future<Map<String, dynamic>> _turn(
    String id,
    Map<String, dynamic> body,
    _Task task, {
    bool image = false,
    bool once = false,
    void Function(Map<String, dynamic>)? emit,
    Future<void>? cancelSignal,
  }) async {
    final ticket = const Uuid().v4();
    var cancelled = false;
    unawaited(
      cancelSignal?.then((_) {
        cancelled = true;
      }),
    );
    final (key, provider) = await _local((store) async {
      if (store.id != id || store.key == null) throw _changed;
      if (!store.available) throw _funds;
      // A key pasted into the composer or present in OCR output may only be
      // used as the Authorization header, never as a model input.
      if (_containsKey(body, store.key!)) {
        throw blockedContent;
      }
      if (image && !store.supportsImages) {
        throw const DeepSeekException('当前连接不支持图片，请先在本机提取文字');
      }
      if (task == _Task.recognition && !once) {
        final consent = await AiUseDisclosureService().hasRecognitionConsent(
          id,
          image: image,
        );
        if (!consent) {
          throw const DeepSeekException('请先确认本次云端识别的上传授权');
        }
      }
      if (cancelled) throw _cancelled;
      final selected = store.provider;
      await _UsageLog(
        store.prefs,
        id,
      ).begin(ticket, task, _clock(), priced: selected._priced);
      return (store.key!, selected);
    });
    try {
      if (cancelled) {
        await _local((store) => _UsageLog(store.prefs, id).discard(ticket));
        throw _cancelled;
      }
      final frames = emit == null ? null : _OpenAIFrames(key, emit);
      Map<String, dynamic>? response;
      try {
        response = await _request(
          provider,
          key,
          '/chat/completions',
          body: {
            ...body,
            'model': provider.model,
            if (provider.isDeepSeek) 'thinking': {'type': 'disabled'},
            'stream': frames != null,
            'max_tokens': task == _Task.recognition ? 512 : 2048,
          },
          cancelSignal: cancelSignal,
          read: frames?.read,
        );
      } finally {
        await _local((store) async {
          await _UsageLog(
            store.prefs,
            id,
          ).finish(ticket, response?['usage'] ?? frames?.confirmedUsage);
          if (id != store.id) throw _changed;
        });
      }
      if (cancelled) throw _cancelled;
      if (_containsKey(response['choices'], key)) throw _invalid;
      return response;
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
    ModelProviderConfig provider,
    String key,
    String path, {
    Map<String, dynamic>? body,
    Future<void>? cancelSignal,
    Future<Map<String, dynamic>> Function(http.StreamedResponse)? read,
  }) async {
    final client = _client();
    try {
      final request =
          http.AbortableRequest(
              body == null ? 'GET' : 'POST',
              Uri.parse('${provider.endpoint}$path'),
              abortTrigger: cancelSignal,
            )
            ..followRedirects = false
            ..headers['Authorization'] = 'Bearer $key';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final future = client.send(request);
      final timeout = Duration(seconds: body == null ? 15 : 90);
      Future<T> guarded<T>(Future<T> operation) => Future.any([
        operation,
        if (cancelSignal != null) cancelSignal.then<T>((_) => throw _cancelled),
      ]).timeout(timeout);
      final response = await guarded(future);
      switch (response.statusCode) {
        case 200:
          break;
        case 401 || 403:
          throw const DeepSeekException('API Key 无效或无权访问');
        case 402:
          if (provider.isDeepSeek) throw _funds;
          throw const DeepSeekException('模型服务额度不足，请检查服务商账户');
        case 404 || 405 || 501 when path == '/models':
          throw _models;
        case 400 || 422 when body?.containsKey('tools') == true:
          throw const DeepSeekException('当前模型可能不支持工具调用，请换用支持该功能的模型');
        case 429:
          throw const DeepSeekException('请求过于频繁，请稍后重试');
        case >= 300 && < 400:
          throw const DeepSeekException('已拒绝模型服务重定向，请核对接口根地址');
        default:
          throw const DeepSeekException('模型服务请求失败，请稍后重试');
      }
      if (read != null) return await guarded(read(response));
      final data = jsonDecode(
        utf8.decode(await guarded(response.stream.toBytes())),
      );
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
