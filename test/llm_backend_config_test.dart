import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeepSeekFixture fx;
  late LlmConfigService service;
  const pref = LlmBackendConfig.preferenceKey;
  const official = {
    'provider': 'deepSeek',
    'endpoint': 'https://api.deepseek.com/v1',
    'apiKey': 'sk-original',
    'modelName': 'old-model',
    'isMultimodal': true,
    'extraParamsJson': '{"model":"not-allowed"}',
  };
  const custom = {
    'provider': 'custom',
    'endpoint': 'https://other.invalid',
    'apiKey': 'sk-custom',
    'modelName': 'a',
  };
  void legacy(
    Map<String, Object> cloud, {
    String backend = 'openAiCompatible',
  }) {
    SharedPreferences.setMockInitialValues({
      pref: jsonEncode({
        'backendType': backend,
        'cloud': cloud,
        'cloudConfigs': {'deepSeek': official, 'custom': custom},
      }),
    });
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fx = DeepSeekFixture();
    service = LlmConfigService(adapter: fx.adapter);
  });

  test('manual is the default, selecting local survives restart', () async {
    final initial = await service.load();
    expect(initial.backendType, LlmBackendType.unset);
    expect(initial.isConfigured, false);
    await service.save(initial.copyWith(backendType: LlmBackendType.localMnn));
    expect((await service.load()).backendType, LlmBackendType.localMnn);
    expect(fx.requests, isEmpty);
  });

  test(
    'migrates both copies without network, explicit reuse sends no documents',
    () async {
      legacy(official);
      expect((await service.load()).isConfigured, false);
      expect((await fx.adapter.account()).canReuseLegacy, true);
      expect(fx.requests, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(pref)!;
      expect(raw, isNot(contains('cloud')));
      expect(raw, isNot(contains('sk-')));
      expect(fx.vault.value, contains('sk-custom'));
      final account = await fx.adapter.connectLegacy();
      expect(account.connected, true);
      expect(account.canReuseLegacy, false);
      expect(account.hasLegacy, true);
      expect((await service.load()).backendType, LlmBackendType.unset);
      expect(fx.requests.map((r) => r.url.path), ['/user/balance', '/models']);
      for (final req in fx.requests) {
        expect(req.method, 'GET');
        expect(req.body, isEmpty);
        expect(req.headers['authorization'], 'Bearer sk-original');
      }
      await fx.adapter.disconnect();
      expect(fx.vault.value, isNot(contains('sk-original')));
      expect(fx.vault.value, contains('sk-custom'));
      await fx.adapter.removeLegacy();
      expect(fx.vault.value, isNot(contains('sk-')));
    },
  );

  test(
    'no dormant key, third-party, lookalike or cleartext origin is reused',
    () async {
      for (final entry in [
        custom,
        {...official, 'provider': 'custom'},
        {...official, 'endpoint': 'http://api.deepseek.com'},
        {...official, 'endpoint': 'https://api.deepseek.com.example.com'},
        {...official, 'endpoint': 'https://api.deepseek.com@other.invalid/'},
      ]) {
        fx = DeepSeekFixture();
        legacy(entry);
        final account = await fx.adapter.account();
        expect(account.hasLegacy, true);
        expect(account.canReuseLegacy, false);
        await expectLater(
          fx.adapter.connectLegacy(),
          throwsA(isA<DeepSeekException>()),
        );
        expect(fx.requests, isEmpty);
      }
    },
  );

  test(
    'failed read-back preserves originals and local access, retry is idempotent',
    () async {
      legacy(official, backend: 'localMnn');
      fx.vault.ignoreWrites = true;
      expect((await service.load()).backendType, LlmBackendType.localMnn);
      await expectLater(
        fx.adapter.account(),
        throwsA(isA<DeepSeekException>()),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(pref), contains('sk-custom'));
      fx.vault.ignoreWrites = false;
      await fx.adapter.account();
      final encryptedSource = fx.vault.value;
      expect(prefs.getString(pref), isNot(contains('sk-')));
      legacy(official, backend: 'localMnn');
      expect((await service.load()).backendType, LlmBackendType.localMnn);
      expect(fx.vault.value, encryptedSource);
      expect(fx.requests, isEmpty);
    },
  );

  test(
    'credential changes invalidate cloud selection and image grants',
    () async {
      final a = await fx.adapter.connect('sk-one');
      final config = await service.load();
      expect(config.connectionId, a.connectionId);
      await service.save(
        config.copyWith(
          backendType: LlmBackendType.openAiCompatible,
          cloud: config.cloud.copyWith(isMultimodal: true),
        ),
      );
      final old = await service.load();
      expect(old.cloud.isMultimodal, true);
      final b = await fx.adapter.connect('sk-two');
      expect(b.connectionId, isNot(a.connectionId));
      final next = await service.load();
      expect(next.cloud.isMultimodal, false);
      expect(next.backendType, LlmBackendType.unset);
      await expectLater(service.save(old), throwsA(isA<DeepSeekException>()));
      expect(fx.vault.value, isNot(contains('sk-one')));
    },
  );
}
