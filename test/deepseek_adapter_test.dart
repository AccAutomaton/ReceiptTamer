import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/services/ai_use_disclosure_service.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/data/services/llm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeepSeekFixture fx;
  late DeepSeekAdapter adapter;
  late String id;
  const key = 'sk-test-data-not-a-credential';
  const prompt = '不应出现在本机用量中的正文';
  final fails = throwsA(isA<DeepSeekException>());
  Future<String> send({bool allowed = true, Future<void>? cancel}) =>
      adapter.chat(
        connectionId: id,
        consented: allowed,
        messages: const [
          {'role': 'user', 'content': prompt},
        ],
        cancelSignal: cancel,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fx = DeepSeekFixture();
    adapter = fx.adapter;
    id = (await adapter.connect(key)).connectionId!;
  });

  test(
    'verification is metadata only, chat consent is independent, no redirects',
    () async {
      expect(fx.requests.map((r) => r.url.path), ['/user/balance', '/models']);
      final account = await adapter.account();
      expect(account.balances.single.total, '22.12');
      expect(account.balances.single.granted, '0.02');
      expect(account.balances.single.toppedUp, '22.10');
      await expectLater(send(allowed: false), fails);
      await expectLater(
        adapter.chat(
          connectionId: id,
          messages: const [
            {'role': 'user', 'content': 'mistakenly pasted $key'},
          ],
          consented: true,
        ),
        fails,
      );
      expect(fx.requests, hasLength(2));
      expect((await adapter.account()).today.requests, 0);
      expect(await send(), contains('商店'));
      for (final req in fx.requests) {
        expect(req.url.origin, 'https://api.deepseek.com');
        expect(req.followRedirects, false);
        expect(req.headers['authorization'], 'Bearer $key');
        expect(req.url.toString(), isNot(contains(key)));
        expect(req.body, isNot(contains(key)));
      }
      final req = fx.requests.last;
      expect(req.url.path, '/chat/completions');
      final body = jsonDecode(req.body) as Map;
      expect(body['model'], 'deepseek-flash');
      expect(body['thinking'], {'type': 'disabled'});
      expect(body['messages'], [
        {'role': 'user', 'content': prompt},
      ]);
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getKeys().map(prefs.get).join();
      expect(stored, isNot(contains(key)));
      expect(stored, isNot(contains(prompt)));
      expect(stored, isNot(contains('商店')));
    },
  );

  test(
    'failed replacement never displaces the prior connection or reveals secrets',
    () async {
      fx.available = false;
      await expectLater(adapter.connect('sk-other'), fails);
      fx.available = true;
      fx.grantModel = false;
      await expectLater(adapter.connect('sk-other'), fails);
      for (final code in [301, 401, 402, 429, 500, 200]) {
        fx.intercept = (_) async => http.Response('secret $key', code);
        await expectLater(
          adapter.connect('sk-other'),
          throwsA(
            isA<DeepSeekException>().having(
              (error) => error.toString(),
              'safe message',
              isNot(contains(key)),
            ),
          ),
        );
      }
      fx.intercept = (_) async => throw Exception('network $key');
      await expectLater(adapter.connect('sk-other'), fails);
      fx.intercept = null;
      fx.grantModel = true;
      fx.vault.failAfterNextWrite = true;
      await expectLater(adapter.connect('sk-other'), fails);
      expect((await adapter.account()).connectionId, id);
      fx.vault.ignoreWrites = true;
      await expectLater(adapter.connect('sk-other'), fails);
      expect((await adapter.account()).connectionId, id);
      expect(fx.vault.value, isNot(contains('sk-other')));
      expect(await send(), contains('商店'));
    },
  );

  test(
    'usage accounts for cache and Beijing peak periods at request time',
    () async {
      fx.now = DateTime.utc(2026, 12, 10, 2);
      await send();
      var usage = (await adapter.account()).today;
      expect(usage.input, 100);
      expect(usage.cacheHit, 90);
      expect(usage.cacheMiss, 10);
      expect(usage.output, 5);
      expect(usage.estimatedCny, closeTo(0.0000636, 1e-12));
      fx.now = DateTime.utc(2026, 12, 12, 2);
      await send();
      final account = await adapter.refresh();
      expect(account.connectionId, id);
      expect(account.today.estimatedCny, closeTo(0.0000318, 1e-12));
      expect(account.month.chatRequests, 2);
      expect(account.month.estimatedCny, closeTo(0.0000954, 1e-12));
      fx.now = DateTime.utc(2027, 1, 1, 2);
      await send();
      usage = (await adapter.account()).month;
      expect(usage.requests, 1);
      expect(usage.estimatedCny, closeTo(0.0000318, 1e-12));
    },
  );

  test(
    'missing usage and interrupted or cancelled requests remain unconfirmed',
    () async {
      fx.intercept = (_) async => jsonResponse({
        'choices': [
          {
            'message': {'content': '答复'},
          },
        ],
      });
      await send();
      fx.intercept = (_) async => throw Exception(prompt);
      await expectLater(send(), fails);
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final cancel = Completer<void>();
      fx.intercept = (_) {
        started.complete();
        return response.future;
      };
      final result = send(cancel: cancel.future);
      await started.future;
      cancel.complete();
      await expectLater(result, fails);
      response.complete(jsonResponse({}));
      final usage = (await adapter.account()).today;
      expect(usage.unconfirmed, 3);
      expect(usage.estimatedCny, isNull);
      expect(fx.requests.where((r) => r.method == 'POST'), hasLength(3));
    },
  );

  test(
    'a late reply cannot enter the next session or change its usage',
    () async {
      final started = Completer<void>();
      final response = Completer<http.Response>();
      fx.intercept = (_) {
        started.complete();
        return response.future;
      };
      final result = send();
      await started.future;
      await adapter.disconnect();
      fx.intercept = null;
      final next = await adapter.connect('sk-next');
      response.complete(
        jsonResponse({
          'choices': [
            {
              'message': {'content': 'old'},
            },
          ],
          'usage': {
            'prompt_tokens': 1,
            'completion_tokens': 2,
            'prompt_cache_hit_tokens': 0,
            'prompt_cache_miss_tokens': 1,
          },
        }),
      );
      await expectLater(result, fails);
      await expectLater(send(), fails);
      expect(next.connectionId, isNot(id));
      expect((await adapter.account()).month.requests, 0);
    },
  );

  test(
    'form OCR shares the account but checks separate image and text authorization',
    () async {
      final configService = LlmConfigService(adapter: adapter);
      final service = LlmService(configService: configService);
      final grants = AiUseDisclosureService();
      final config = await configService.load();
      await configService.save(
        config.copyWith(
          backendType: LlmBackendType.openAiCompatible,
          cloud: config.cloud.copyWith(isMultimodal: true),
        ),
      );
      Future<OcrResult> text() =>
          service.extractStructuredDataFromText('金额 31.50', OcrType.order);
      Future<OcrResult> photo() => service.extractStructuredDataFromImage(
        imageBytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/jpeg',
        type: OcrType.order,
      );
      expect((await text()).success, false);
      expect(fx.requests, hasLength(2));
      await grants.rememberRecognitionConsent(id, image: false);
      expect((await text()).success, true);
      expect(fx.requests.last.body, contains('金额 31.50'));
      expect(fx.requests.last.body, isNot(contains('image_url')));
      expect((await photo()).success, false);
      expect(fx.requests, hasLength(3));
      await grants.rememberRecognitionConsent(id, image: true);
      expect((await photo()).success, true);
      expect(fx.requests.last.body, contains('data:image/jpeg;base64,AQID'));
      expect((await adapter.account()).today.recognitionRequests, 2);
      await grants.revokeRecognitionConsent(id);
      expect((await text()).success, false);
      expect(fx.requests, hasLength(4));
    },
  );
}
