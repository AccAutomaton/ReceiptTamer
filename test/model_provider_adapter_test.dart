import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secret = 'sk-test-provider-credential';
  const base = 'https://gateway.invalid/openai/v1';
  const model = 'vendor/chat:free';
  const custom = ModelProviderConfig(
    isDeepSeek: false,
    endpoint: base,
    model: model,
  );
  const vision = ModelProviderConfig(
    isDeepSeek: false,
    endpoint: base,
    model: model,
    images: true,
  );
  final rejected = throwsA(isA<DeepSeekException>());
  late DeepSeekFixture fx;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fx = DeepSeekFixture();
  });

  Future<String> ask(DeepSeekAccount account) => fx.adapter.chat(
    connectionId: account.connectionId!,
    messages: const [
      {'role': 'user', 'content': '你好'},
    ],
    consented: true,
  );

  http.Response answer({bool cacheSplit = false}) => jsonResponse({
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'content': '答复'},
      },
    ],
    'usage': {
      'prompt_tokens': 7,
      'completion_tokens': 3,
      if (cacheSplit) ...{
        'prompt_cache_hit_tokens': 2,
        'prompt_cache_miss_tokens': 5,
      } else
        'prompt_tokens_details': {'cached_tokens': 2},
    },
  });

  test('官方模型名称可刷新，连接、请求和计费始终使用原始 ID', () async {
    const id = DeepSeekAdapter.modelId;
    final original = await fx.adapter.connect(secret);
    var name = 'DeepSeek 官方展示名';
    fx.intercept = (r) async => switch (r.url.path) {
      '/user/balance' => jsonResponse({
        'is_available': true,
        'balance_infos': jsonDecode(fx.vault.value!)['balances'],
      }),
      '/models' => jsonResponse({
        'data': [
          {'id': id, 'name': name},
          {'id': 'other', 'name': '另一模型'},
        ],
      }),
      _ => answer(cacheSplit: true),
    };
    final oldVault = jsonDecode(fx.vault.value!) as Map;
    oldVault.remove('modelNames');
    fx.vault.value = jsonEncode(oldVault);
    expect((await fx.adapter.account()).provider.modelLabel, id);
    final fresh = await fx.adapter.refresh();
    expect(fresh.provider.modelLabel, name);
    expect(fresh.modelNames['other'], '另一模型');
    expect((await fx.adapter.account()).provider.modelLabel, name);
    name = '官方新名称';
    final renamed = await fx.adapter.refresh();
    expect(renamed.provider.modelLabel, name);
    expect(renamed.connectionId, original.connectionId);
    expect(await ask(renamed), '答复');
    expect(jsonDecode(fx.requests.last.body)['model'], id);
    expect((await fx.adapter.account()).today.estimatedCny, isNotNull);
  });

  test('normalize only unambiguous HTTPS API roots and model IDs', () {
    final provider = const ModelProviderConfig(
      isDeepSeek: false,
      endpoint: ' https://Gateway.INVALID:443/openai/v1/ ',
      model: ' $model ',
    ).validated();
    expect(provider.endpoint, base);
    expect(provider.label, 'gateway.invalid');
    expect(provider.modelLabel, model);
    expect(const ModelProviderConfig().modelLabel, DeepSeekAdapter.modelId);
    expect(const ModelProviderConfig(endpoint: base).validated, rejected);
    for (final endpoint in [
      'http://gateway.invalid',
      'https://@gateway.invalid',
      'https://user:pass@gateway.invalid',
      'https://gateway.invalid:65536',
      '$base?api_key=value',
      '$base#anchor',
      '$base/../other',
      '$base/%2Fother',
      '$base//other',
      '$base/chat/completions',
      '$base/models',
      '$base\\other',
    ]) {
      expect(
        ModelProviderConfig(isDeepSeek: false, endpoint: endpoint).validated,
        rejected,
        reason: endpoint,
      );
    }
    for (final id in ['', 'two words', 'id\nsecret', 'id?token=secret']) {
      expect(ModelProviderConfig(model: id).validated, rejected);
    }
  });

  test(
    'a compatible API uses its own root and never inherits Flash pricing',
    () async {
      await fx.adapter.connect('sk-old');
      fx.requests.clear();
      fx.intercept = (request) async => request.method == 'GET'
          ? jsonResponse({
              'data': [
                {'id': DeepSeekAdapter.modelId},
              ],
            })
          : answer();
      final account = await fx.adapter.configure(
        const ModelProviderConfig(isDeepSeek: false, endpoint: base),
        key: secret,
      );
      expect(account.balances, isEmpty);
      expect(account.provider.modelLabel, DeepSeekAdapter.modelId);
      expect(account.today.estimatedCny, isNull);
      expect(await ask(account), '答复');
      expect(fx.requests.map((req) => '${req.method} ${req.url}'), [
        'GET $base/models',
        'POST $base/chat/completions',
      ]);
      for (final request in fx.requests) {
        expect(request.followRedirects, isFalse);
        expect(request.headers['Authorization'], 'Bearer $secret');
        expect(request.body, isNot(contains(secret)));
      }
      final body = jsonDecode(fx.requests.last.body) as Map;
      expect(body['model'], DeepSeekAdapter.modelId);
      expect(
        body.keys,
        unorderedEquals(['model', 'messages', 'max_tokens', 'stream']),
      );
      final usage = (await fx.adapter.account()).today;
      expect(usage.requests, 1);
      expect(usage.unconfirmed, 0);
      expect(usage.input, 7);
      expect(usage.output, 3);
      expect(usage.cacheHit, 2);
      expect(usage.estimatedCny, isNull);
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getKeys().map(prefs.get).join();
      for (final sensitive in [secret, base, DeepSeekAdapter.modelId]) {
        expect(stored, isNot(contains(sensitive)));
      }
    },
  );

  test('a stored key stays bound to its provider and exact API root', () async {
    await fx.adapter.connect('sk-old');
    fx.requests.clear();
    await expectLater(
      fx.adapter.configure(const ModelProviderConfig(isDeepSeek: false)),
      rejected,
    );
    expect(fx.requests, isEmpty);
    fx.intercept = (r) async => r.method == 'GET'
        ? jsonResponse({
            'data': [
              {'id': model},
              {'id': 'new-model'},
            ],
          })
        : answer();
    final first = await fx.adapter.configure(custom, key: secret);
    await ask(first);
    final same = await fx.adapter.refresh();
    expect(same.connectionId, first.connectionId);
    expect(same.today.requests, 1);
    fx.requests.clear();
    for (final endpoint in [
      'https://other.invalid/openai/v1',
      'https://gateway.invalid:8443/openai/v1',
      'https://gateway.invalid',
      '$base/project',
    ]) {
      await expectLater(
        fx.adapter.configure(
          ModelProviderConfig(
            isDeepSeek: false,
            endpoint: endpoint,
            model: model,
          ),
        ),
        rejected,
      );
    }
    expect(fx.requests, isEmpty);
    final next = await fx.adapter.configure(
      const ModelProviderConfig(
        isDeepSeek: false,
        endpoint: base,
        model: 'new-model',
      ),
    );
    expect(next.connectionId, isNot(first.connectionId));
    expect(next.today.requests, 0);
    await expectLater(ask(first), rejected);
    expect(fx.requests.single.headers['Authorization'], 'Bearer $secret');
    await ask(next);
    expect(jsonDecode(fx.requests.last.body)['model'], 'new-model');
    final rotated = await fx.adapter.configure(next.provider, key: 'sk-new');
    expect(rotated.connectionId, isNot(next.connectionId));
    expect(rotated.today.requests, 0);
  });

  test(
    'custom image capability follows reported modalities with a manual fallback',
    () async {
      List<String>? modalities;
      fx.intercept = (r) async => r.method == 'GET'
          ? jsonResponse({
              'data': [
                {'id': model, 'input_modalities': ?modalities},
              ],
            })
          : answer();
      Future<String> photo(DeepSeekAccount account) => fx.adapter.recognizeOnce(
        connectionId: account.connectionId!,
        request: LlmRequest(
          '提取',
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/jpeg',
        ),
        consented: true,
      );
      final first = await fx.adapter.configure(custom, key: secret);
      expect(first.supportsImages, isFalse);
      await expectLater(photo(first), rejected);
      final enabled = await fx.adapter.configure(vision);
      expect(enabled.connectionId, isNot(first.connectionId));
      expect(enabled.supportsImages, isTrue);
      expect(await photo(enabled), '答复');
      expect(fx.requests.last.body, contains('data:image/jpeg;base64,AQID'));
      modalities = ['text'];
      final restricted = await fx.adapter.refresh();
      expect(restricted.supportsImages, isFalse);
      await expectLater(photo(restricted), rejected);
      expect(fx.requests.where((r) => r.method == 'POST'), hasLength(1));
      modalities = ['text', 'image'];
      final reported = await fx.adapter.configure(custom);
      expect(reported.supportsImages, isTrue);
      expect(await photo(reported), '答复');
    },
  );

  test(
    'pre-provider accounts retain their identity until an official model switch',
    () async {
      final old = await fx.adapter.connect(secret);
      final original = jsonDecode(fx.vault.value!) as Map;
      original.remove('provider');
      original.remove('modelIds');
      fx.vault.value = jsonEncode(original);
      final restored = await fx.adapter.account();
      expect(restored.connectionId, old.connectionId);
      expect(restored.provider.isDeepSeek, isTrue);
      expect(restored.provider.model, DeepSeekAdapter.modelId);
      expect(restored.modelIds, isEmpty);
      fx.requests.clear();
      const other = 'deepseek-v4-pro';
      fx.intercept = (r) async => switch (r.url.path) {
        '/user/balance' => jsonResponse({
          'is_available': true,
          'balance_infos': original['balances'],
        }),
        '/models' => jsonResponse({
          'data': [
            {'id': DeepSeekAdapter.modelId},
            {
              'id': other,
              'input_modalities': ['text'],
            },
          ],
        }),
        _ => answer(cacheSplit: true),
      };
      final selected = await fx.adapter.configure(
        const ModelProviderConfig(model: other),
      );
      expect(selected.connectionId, isNot(old.connectionId));
      expect(selected.balances.single.total, '22.12');
      expect(
        selected.modelIds,
        unorderedEquals([DeepSeekAdapter.modelId, other]),
      );
      expect(selected.supportsImages, isFalse);
      expect(fx.requests.map((r) => r.url.path), ['/user/balance', '/models']);
      expect(await ask(selected), '答复');
      expect(jsonDecode(fx.requests.last.body)['model'], other);
      final usage = (await fx.adapter.account()).today;
      expect(usage.estimatedCny, isNull);
      expect(usage.output, 3);
    },
  );

  test(
    'model list is bounded, deduplicated, secret-free and kept in the vault',
    () async {
      fx.intercept = (_) async => jsonResponse({
        'data': [
          null,
          {'id': 10},
          {'id': 'malformed id'},
          {'id': 'echo-$secret'},
          {'id': 'blank', 'name': '   '},
          {'id': 'leak', 'name': 'echo-$secret'},
          {'id': 'control', 'name': 'a\nb'},
          {'id': 'other', 'name': 42},
          for (int i = 0; i < 125; i++)
            {'id': 'choice-$i', 'name': 'Choice $i'},
          {'id': model, 'name': '  兼容模型  '},
          {'id': model, 'name': 'duplicate'},
        ],
      });
      final created = await fx.adapter.configure(custom, key: secret);
      expect(created.modelIds, hasLength(100));
      expect(created.modelIds.toSet(), hasLength(100));
      expect(created.modelIds, contains(model));
      expect(created.modelIds, contains('choice-0'));
      expect(created.modelIds, isNot(contains('malformed id')));
      expect(created.modelIds.join(), isNot(contains(secret)));
      final reloaded = await fx.adapter.account();
      expect(reloaded.modelIds, created.modelIds);
      expect(reloaded.provider.modelLabel, '兼容模型');
      expect(reloaded.modelNames['choice-0'], 'Choice 0');
      expect(reloaded.modelNames.keys, everyElement(isIn(reloaded.modelIds)));
      for (final id in ['blank', 'leak', 'control', 'other']) {
        expect(reloaded.modelNames, isNot(contains(id)));
      }
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().map(prefs.get).join(),
        isNot(contains('choice-0')),
      );
    },
  );

  test(
    'no paid probe or connection replacement when metadata verification fails',
    () async {
      final old = await fx.adapter.connect('sk-old');
      final original = fx.vault.value;
      fx.requests.clear();
      for (final response in [
        for (final status in [301, 404, 405, 501, 200])
          http.Response('echo $secret', status),
        jsonResponse({'data': []}),
        jsonResponse({
          'data': [
            {'id': 'other'},
          ],
        }),
        jsonResponse({
          'models': [model],
        }),
      ]) {
        fx.intercept = (_) async => response;
        await expectLater(
          fx.adapter.configure(custom, key: secret),
          throwsA(
            isA<DeepSeekException>().having(
              (e) => e.message,
              'message',
              isNot(contains(secret)),
            ),
          ),
        );
        expect(fx.vault.value, original);
      }
      fx.intercept = (_) async => jsonResponse({
        'data': [
          {'id': model},
        ],
      });
      fx.vault.failAfterNextWrite = true;
      await expectLater(fx.adapter.configure(custom, key: secret), rejected);
      expect(fx.vault.value, original);
      expect((await fx.adapter.account()).connectionId, old.connectionId);
      for (final request in fx.requests) {
        expect(request.method, 'GET');
        expect(request.url.toString(), '$base/models');
        expect(request.followRedirects, isFalse);
      }
    },
  );
}
