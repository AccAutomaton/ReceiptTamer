import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Exercise Android Keystore and the real plugin channel on a blank test
/// device. No HTTP request leaves the process.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('旧凭据迁入 Android Keystore 保护的存储，重建客户端仍可验证和断开', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    const vault = DeepSeekVault();
    const preference = LlmBackendConfig.preferenceKey;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(preference) || await vault.read() != null) {
      fail('请在无现存配置的专用测试设备上运行');
    }
    const marker = 'synthetic-credential-never-sent';
    await prefs.setString(
      preference,
      jsonEncode({
        'backendType': 'openAiCompatible',
        'cloud': {
          'provider': 'deepSeek',
          'endpoint': 'https://api.deepseek.com/v1',
          'apiKey': marker,
        },
      }),
    );
    final requests = <String>[];
    DeepSeekAdapter create() => DeepSeekAdapter(
      clientFactory: () => MockClient((request) async {
        requests.add(request.url.path);
        expect(request.url.host, DeepSeekAdapter.host);
        expect(request.headers['authorization'] == 'Bearer $marker', isTrue);
        return http.Response(
          jsonEncode(switch (request.url.path) {
            '/user/balance' => {
              'is_available': true,
              'balance_infos': [
                {
                  'currency': 'CNY',
                  'total_balance': '1',
                  'granted_balance': '0',
                  'topped_up_balance': '1',
                },
              ],
            },
            '/models' => {
              'data': [
                {'id': DeepSeekAdapter.modelId},
              ],
            },
            _ => throw StateError('验证时不允许调用其他接口'),
          }),
          200,
        );
      }),
    );
    final first = create();
    addTearDown(first.dispose);
    expect((await first.account()).canReuseLegacy, isTrue);
    expect(requests, isEmpty);
    await prefs.reload();
    expect(prefs.getString(preference)!.contains(marker), isFalse);
    final second = create();
    addTearDown(second.dispose);
    expect((await second.connectLegacy()).connected, isTrue);
    expect(requests, ['/user/balance', '/models']);
    expect((await first.account()).connected, isTrue);
    await second.disconnect();
    expect((await first.account()).connected, isFalse);
    expect((await vault.read())?.contains(marker) ?? false, isFalse);
    await prefs.remove(preference);
  });
}
