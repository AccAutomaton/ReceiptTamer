import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';

class MemoryVault extends DeepSeekVault {
  String? value;
  bool ignoreWrites = false;
  bool failAfterNextWrite = false;
  bool _unreadable = false;
  @override
  Future<void> write(String json) async {
    if (!ignoreWrites) value = json;
    _unreadable = failAfterNextWrite;
    failAfterNextWrite = false;
  }

  @override
  Future<String?> read() async {
    if (_unreadable) throw StateError('Unable to verify a write');
    return value;
  }
}

http.Response jsonResponse(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

class DeepSeekFixture {
  final vault = MemoryVault();
  final requests = <http.Request>[];
  bool available = true;
  bool grantModel = true;
  Future<http.Response> Function(http.Request)? intercept;
  DateTime now = DateTime.utc(2026, 12, 10, 2);
  late final adapter = DeepSeekAdapter(
    vault: vault,
    clock: () => now,
    clientFactory: () => MockClient((request) async {
      requests.add(request);
      if (intercept != null) return intercept!(request);
      switch (request.url.path) {
        case '/user/balance':
          return jsonResponse({
            'is_available': available,
            'balance_infos': [
              {
                'currency': 'CNY',
                'total_balance': '22.12',
                'granted_balance': '0.02',
                'topped_up_balance': '22.10',
              },
            ],
          });
        case '/models':
          return jsonResponse({
            'data': [
              if (grantModel)
                {
                  'id': 'deepseek-flash',
                  'input_modalities': ['text', 'image'],
                },
            ],
          });
        case '/chat/completions':
          return jsonResponse({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{"amount":"31.50","shopName":"商店"}'},
              },
            ],
            'usage': {
              'prompt_tokens': 100,
              'prompt_cache_hit_tokens': 90,
              'prompt_cache_miss_tokens': 10,
              'completion_tokens': 5,
            },
          });
        default:
          throw StateError('Unexpected URL');
      }
    }),
  );
}
