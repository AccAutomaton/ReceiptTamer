import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_agent_core/dart_agent_core.dart'
    show
        UserMessage,
        ModelMessage,
        LLMMessage,
        AgentState,
        AgentController,
        AfterCallLLMEvent,
        PlanChangedEvent,
        PlanMode,
        Tool,
        ToolParameterMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:receipt_tamer/application/assistant/read_agent.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/ai_use_disclosure_service.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

Map<String, dynamic> _call(
  String id,
  String args, {
  String name = 'orders_search',
}) => {
  'type': 'function',
  'id': id,
  'function': {'name': name, 'arguments': args},
};

http.Response _answer({
  List<Map<String, dynamic>>? calls,
  String? finish,
  String? text,
}) => jsonResponse({
  'choices': [
    {
      'finish_reason': finish ?? (calls == null ? 'stop' : 'tool_calls'),
      'message': {
        'role': 'assistant',
        'content': text,
        'reasoning_content': '绝不回传内部推理',
        'tool_calls': ?calls,
      },
    },
  ],
  'usage': {
    'prompt_tokens': 10,
    'prompt_cache_hit_tokens': 2,
    'prompt_cache_miss_tokens': 8,
    'completion_tokens': 4,
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'sk-fake-not-a-credential';
  const messages = [
    {'role': 'system', 'content': '只读'},
    {'role': 'user', 'content': '本月有哪些？'},
    {'role': 'assistant', 'content': '有两笔。'},
    {'role': 'user', 'content': '再按今日查询'},
  ];
  List<LLMMessage> input() => [
    UserMessage.text(messages[1]['content']!),
    ModelMessage(model: 'deepseek-flash', textOutput: messages[2]['content']),
    UserMessage.text(messages[3]['content']!),
  ];
  late DeepSeekFixture fx;
  late String id;
  late Completer<void> stop;
  late List<Map<String, dynamic>> executed;
  late Tool tool;
  final rejected = throwsA(isA<DeepSeekException>());

  Future<String> run({List<Tool>? tools, void Function(String)? onDelta}) =>
      ReceiptAgent(fx.adapter, maxRequests: 4, maxCalls: 6).run(
        connectionId: id,
        input: input(),
        system: [messages.first['content']!],
        cancelSignal: stop.future,
        onDelta: onDelta,
        tools: tools ?? [tool],
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fx = DeepSeekFixture();
    id = (await fx.adapter.connect(key)).connectionId!;
    fx.requests.clear();
    stop = Completer<void>();
    executed = [];
    tool = Tool(
      parameterMode: ToolParameterMode.object,
      name: 'orders_search',
      description: '查询已授权订单',
      parameters: const {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'page': {'type': 'integer', 'minimum': 1, 'maximum': 8},
          'period': {
            'type': 'string',
            'enum': ['today', 'month'],
          },
        },
        'required': ['page'],
      },
      executable: (Map<String, dynamic> args) async {
        executed.add(args);
        return {'count': args['page'], 'shop': '示例店铺'};
      },
    );
  });

  test(
    'an entire tool chain runs in memory, roundtrips IDs, and meters each HTTP call',
    () async {
      final records = <LogRecord>[];
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(subscription.cancel);
      final calls = [
        _call('c1', '{"page":1,"period":"today"}'),
        _call('c2', '{"page":2}'),
      ];
      fx.intercept = (request) async => fx.requests.length == 1
          ? _answer(calls: calls)
          : _answer(text: '两组查询已完成');
      expect(await run(), '两组查询已完成');
      expect(executed, [
        {'page': 1, 'period': 'today'},
        {'page': 2},
      ]);
      expect(fx.requests, hasLength(2));
      for (final req in fx.requests) {
        expect(req.url.toString(), 'https://api.deepseek.com/chat/completions');
        expect(req.headers['authorization'], 'Bearer $key');
        expect(req.body, isNot(contains(key)));
        expect(req.body, isNot(contains('绝不回传内部推理')));
        final data = jsonDecode(req.body);
        expect(data['thinking'], {'type': 'disabled'});
        expect(data['stream'], false);
        expect(data['tools'], [
          {
            'type': 'function',
            'function': {
              'name': tool.name,
              'description': tool.description,
              'parameters': tool.parameters,
            },
          },
        ]);
      }
      final sent = jsonDecode(fx.requests.last.body)['messages'] as List;
      expect(sent[0]['role'], 'system');
      expect(sent.sublist(1, 4), messages.skip(1).toList());
      expect(sent[4]['tool_calls'], calls);
      for (final (i, call) in calls.indexed) {
        expect(sent[5 + i]['role'], 'tool');
        expect(sent[5 + i]['tool_call_id'], call['id']);
        expect(jsonDecode(sent[5 + i]['content']), {
          'count': i + 1,
          'shop': '示例店铺',
        });
      }
      final usage = (await fx.adapter.account()).today;
      expect(usage.chatRequests, 2);
      expect(usage.input, 20);
      expect(usage.output, 8);
      expect(records.where((r) => r.loggerName == 'StatefulAgent'), isEmpty);
      expect(records.map((r) => r.message).join(), isNot(contains('示例店铺')));
      // A subsequent authorization starts without the previous query results.
      expect(await run(tools: []), '两组查询已完成');
      expect(fx.requests.last.body, isNot(contains('示例店铺')));
      expect(jsonDecode(fx.requests.last.body).containsKey('tools'), false);
    },
  );

  test(
    'rejects the entire batch before execution for unapproved names, malformed or invalid parameters',
    () async {
      final first = _call('a', '{"page":1}');
      for (final bad in [
        _call('b', '{}', name: 'orders_create'),
        _call('b', '{"page":1}', name: 'invoices_search'),
        _call('b', '{"page":2,"sql":"unsafe"}'),
        _call('b', '{'),
        _call('b', '{}'),
        _call('b', '{"page":9}'),
        _call('b', '{"page":"2"}'),
        _call('b', '{"page":2,"period":"other"}'),
        _call('a', '{"page":2}'),
      ]) {
        fx.intercept = (_) async => _answer(calls: [first, bad]);
        await expectLater(run(), rejected);
      }
      expect(executed, isEmpty);
      expect(fx.requests, hasLength(9));
    },
  );

  test('原生规划工具随请求生效，嵌套参数先整批检查，缓存命中只结算一次', () async {
    final controller = AgentController();
    addTearDown(controller.close);
    Future<String> withPlan() => ReceiptAgent(fx.adapter).run(
      connectionId: id,
      input: input(),
      system: [messages.first['content']!],
      cancelSignal: stop.future,
      tools: [tool],
      controller: controller,
      planMode: PlanMode.auto,
    );
    final statuses = <String>[];
    final hits = <int?>[];
    controller.on<PlanChangedEvent>((event) {
      statuses.add(event.plan.steps.single.status.name);
    });
    controller.on<AfterCallLLMEvent>(
      (event) => hits.add(event.response.usage?.cachedToken),
    );
    Map<String, dynamic> plan(String status) => _call(
      'plan',
      jsonEncode({
        'todos': [
          {'description': '核对金额', 'status': status},
        ],
      }),
      name: 'write_todos',
    );
    fx.intercept = (_) async =>
        _answer(calls: [_call('q', '{"page":1}'), plan('wrong')]);
    await expectLater(withPlan(), rejected);
    expect(executed, isEmpty);
    expect(statuses, isEmpty);
    fx.intercept = (_) async => fx.requests.length == 2
        ? _answer(calls: [plan('in_progress'), _call('q', '{"page":1}')])
        : _answer(text: '已完成');
    expect(await withPlan(), '已完成');
    await pumpEventQueue();
    expect(statuses, ['in_progress']);
    expect(hits, [2, 2]);
    expect(executed, hasLength(1));
    expect(fx.requests.first.body, contains('write_todos'));
    expect(fx.requests.last.body, contains('tool_call_id'));
    expect((await fx.adapter.account()).today.cacheHit, 6);
    await expectLater(run(), completes);
    expect(fx.requests.last.body, isNot(contains('write_todos')));
  });

  test('未结束的响应、混入非函数调用或缺失用量不产生隐式重试', () async {
    fx.intercept = (_) async => jsonResponse({
      'choices': [
        {
          'message': {'content': '缺少结束标记'},
        },
      ],
    });
    await expectLater(run(), rejected);
    fx.intercept = (_) async => _answer(
      calls: [
        _call('first', '{"page":1}'),
        {..._call('wrong', '{"page":2}'), 'type': 'unknown'},
      ],
    );
    await expectLater(run(), rejected);
    expect(executed, isEmpty);
    fx.intercept = (_) async => jsonResponse({
      'choices': [
        {
          'message': {'content': '已完成'},
          'finish_reason': 'stop',
        },
      ],
    });
    expect(await run(), '已完成');
    fx.intercept = (_) async => http.Response('unavailable', 503);
    await expectLater(run(), rejected);
    expect(fx.requests, hasLength(4));
    final usage = (await fx.adapter.account()).today;
    expect(usage.requests, 4);
    expect(usage.unconfirmed, 3);
    expect(usage.chatRequests, 1);
  });

  test('自定义接口只用当前连接和模型执行只读工具，拒绝旧连接', () async {
    const provider = ModelProviderConfig(
      isDeepSeek: false,
      endpoint: 'https://example.org/openai/v1',
      model: 'ledger-reader',
    );
    fx.intercept = (req) async => jsonResponse({
      'data': [
        {'id': provider.model},
      ],
    });
    final current = await fx.adapter.configure(
      provider,
      key: 'sk-test-model-provider',
    );
    fx.requests.clear();
    await expectLater(run(), rejected);
    expect(fx.requests, isEmpty);
    id = current.connectionId!;
    fx.intercept = (_) async => fx.requests.length == 1
        ? _answer(calls: [_call('first', '{"page":1}')])
        : _answer(text: '已完成');
    expect(await run(), '已完成');
    expect(executed, hasLength(1));
    expect(fx.requests, hasLength(2));
    for (final request in fx.requests) {
      expect(request.url.toString(), '${provider.endpoint}/chat/completions');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['model'], provider.model);
      expect(body.containsKey('thinking'), isFalse);
    }
  });

  test(
    'partial responses and empty results never trigger SDK retries',
    () async {
      fx.intercept = (_) async =>
          _answer(calls: [_call('a', '{"page":1}')], finish: 'length');
      await expectLater(run(), rejected);
      fx.intercept = (_) async => _answer(text: '');
      await expectLater(run(), rejected);
      expect(executed, isEmpty);
      expect(fx.requests, hasLength(2));
    },
  );

  test(
    'identical calls with reordered fields stop before repeating work',
    () async {
      fx.intercept = (_) async => fx.requests.length == 1
          ? _answer(calls: [_call('first', '{"page":1,"period":"today"}')])
          : _answer(calls: [_call('second', '{"period":"today","page":1}')]);
      await expectLater(run(), rejected);
      expect(executed, hasLength(1));
      expect(fx.requests, hasLength(2));
    },
  );

  test('model attempts never exceed the turn budget', () async {
    fx.intercept = (_) async {
      final n = fx.requests.length;
      return _answer(calls: [_call('call$n', '{"page":$n}')]);
    };
    await expectLater(run(), rejected);
    expect(executed, hasLength(3));
    expect(fx.requests, hasLength(4));
    expect((await fx.adapter.account()).today.chatRequests, 4);
  });

  test(
    'a pre-cancelled turn does not dispatch or record any request',
    () async {
      stop.complete();
      await expectLater(run(), rejected);
      await pumpEventQueue();
      expect(fx.requests, isEmpty);
      expect((await fx.adapter.account()).today.requests, 0);
    },
  );

  test(
    'oversized call batches are rejected before the first tool runs',
    () async {
      fx.intercept = (_) async => _answer(
        calls: [for (var i = 1; i <= 7; i++) _call('c$i', '{"page":$i}')],
      );
      await expectLater(run(), rejected);
      expect(executed, isEmpty);
      expect(fx.requests, hasLength(1));
    },
  );

  test(
    'a stopped lookup does not forward its late output or start a queued tool',
    () async {
      final entered = Completer<void>();
      final late = Completer<Map<String, dynamic>>();
      final slow = Tool(
        parameterMode: ToolParameterMode.object,
        name: tool.name,
        description: tool.description,
        parameters: tool.parameters,
        executable: (Map<String, dynamic> args) {
          executed.add(args);
          entered.complete();
          return late.future;
        },
      );
      fx.intercept = (_) async => _answer(
        calls: [_call('c1', '{"page":1}'), _call('c2', '{"page":2}')],
      );
      final result = run(tools: [slow]);
      await entered.future;
      stop.complete();
      await expectLater(result, rejected);
      late.complete({'private': 'discard'});
      await pumpEventQueue();
      expect(executed, hasLength(1));
      expect(fx.requests, hasLength(1));
    },
  );

  test(
    'private tool errors and the bound credential never enter a follow-up request',
    () async {
      fx.intercept = (_) async => _answer(calls: [_call('a', '{"page":1}')]);
      for (final fail in [true, false]) {
        final sensitive = Tool(
          parameterMode: ToolParameterMode.object,
          name: tool.name,
          description: tool.description,
          parameters: tool.parameters,
          executable: (_) async {
            if (fail) throw StateError('private file path');
            return {'private': key};
          },
        );
        await expectLater(
          run(tools: [sensitive]),
          throwsA(
            isA<DeepSeekException>().having(
              (e) => e.message,
              'safe',
              isNot(contains('private')),
            ),
          ),
        );
      }
      expect(fx.requests, hasLength(2));
    },
  );

  test(
    'one-time recognition checks consent, image capability, account and form isolation',
    () async {
      final image = LlmRequest(
        '识别本次发票',
        imageBytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/png',
      );
      Future<String> once(bool allowed) => fx.adapter.recognizeOnce(
        connectionId: id,
        request: image,
        consented: allowed,
        cancelSignal: stop.future,
      );
      await expectLater(once(false), rejected);
      expect(fx.requests, isEmpty);
      expect(await once(true), contains('商店'));
      expect(fx.requests.single.body, contains('data:image/png;base64,AQID'));
      expect((await fx.adapter.account()).today.recognitionRequests, 1);
      expect(
        await AiUseDisclosureService().hasRecognitionConsent(id, image: true),
        false,
      );
      await expectLater(
        fx.adapter.recognize(connectionId: id, request: image),
        rejected,
      );
      fx.intercept = (r) async => r.url.path == '/models'
          ? jsonResponse({
              'data': [
                {
                  'id': 'deepseek-flash',
                  'input_modalities': ['text'],
                },
              ],
            })
          : jsonResponse({
              'is_available': true,
              'balance_infos': [
                {
                  'total_balance': '12.00',
                  'currency': 'CNY',
                  'granted_balance': '0',
                  'topped_up_balance': '12',
                },
              ],
            });
      await fx.adapter.refresh();
      await expectLater(once(true), rejected);
      await fx.adapter.disconnect();
      await expectLater(once(true), rejected);
      expect(fx.requests.where((r) => r.method == 'POST'), hasLength(1));
    },
  );

  test('供应商提供的上下文容量触发原生压缩，摘要和普通请求共享预算且分开计量', () async {
    fx.intercept = (req) async => req.url.path == '/models'
        ? jsonResponse({
            'data': [
              {'id': 'deepseek-flash', 'context_length': 8192},
            ],
          })
        : jsonResponse({
            'is_available': true,
            'balance_infos': [
              {
                'currency': 'CNY',
                'total_balance': '10',
                'granted_balance': '0',
                'topped_up_balance': '10',
              },
            ],
          });
    final account = await fx.adapter.refresh();
    expect(account.contextTokens, 8192);
    fx.requests.clear();
    fx.intercept = (_) async =>
        _answer(text: fx.requests.length == 1 ? '记住之前的单据' : '已核对');
    final state = AgentState.empty();
    state.metadata['promptTokens'] = 5600;
    for (int i = 1; i <= 4; i++) {
      state.history.messages.addAll([
        UserMessage.text('问题 $i', metadata: {'entry': i * 2 - 1}),
        ModelMessage(textOutput: '答复 $i', model: 'deepseek-flash'),
      ]);
    }
    final reply = await ReceiptAgent(fx.adapter, maxRequests: 2).run(
      connectionId: id,
      state: state,
      input: [
        UserMessage.text('下一题', metadata: {'entry': 9}),
      ],
      cancelSignal: stop.future,
      tools: [tool],
      onCompressed: (candidate, through) async => through == 4,
    );
    expect(reply, '已核对');
    expect(state.history.episodicMemories.single.messages, hasLength(4));
    expect(fx.requests, hasLength(2));
    expect(fx.requests.first.body, contains('销售方'));
    expect(fx.requests.last.body, contains('retrieve_memory'));
    final usage = (await fx.adapter.account()).today;
    expect(usage.chatRequests, 1);
    expect(usage.summaryRequests, 1);
    expect(usage.input, 20);
  });

  group('原生增量响应', () {
    const usage = {
      'prompt_tokens': 10,
      'prompt_cache_hit_tokens': 2,
      'prompt_cache_miss_tokens': 8,
      'completion_tokens': 4,
    };
    Map<String, dynamic> delta(Map<String, dynamic> part, [String? finish]) => {
      'choices': [
        {'index': 0, 'delta': part, 'finish_reason': finish},
      ],
    };
    Map<String, dynamic> calls(List<Map<String, dynamic>> value) =>
        delta({'tool_calls': value});
    const done = '[DONE]';
    const metered = {'choices': [], 'usage': usage};
    final finish = delta({}, 'tool_calls');
    final first = calls([
      {'index': 0, ..._call('c1', '{"page":1}')},
    ]);
    http.Response events(List<Object> rows) => http.Response.bytes(
      utf8.encode(
        ': keep-alive\r\n\r\n${rows.map((v) => 'data: ${v is String ? v : jsonEncode(v)}\r\n\r\n').join()}',
      ),
      200,
      headers: {'content-type': 'text/event-stream'},
    );

    test('交错工具用原生序列化与分片合并，末尾用量只记一次，推理和参数不回显', () async {
      final parts = <String>[];
      fx.intercept = (req) async {
        final body = jsonDecode(req.body);
        expect(body['stream'], isTrue);
        expect(body['stream_options']['include_usage'], isTrue);
        expect(body['thinking'], {'type': 'disabled'});
        if (fx.requests.length == 1) {
          return events([
            delta({'role': 'assistant', 'reasoning_content': '内部想法'}),
            delta({'content': '正在核对'}),
            calls([
              {'index': 0, ..._call('c1', '{"pa', name: 'orders_')},
              {'index': 1, ..._call('c2', '{"page":')},
            ]),
            calls([
              {
                'index': 1,
                'function': {'arguments': '2}'},
              },
              {
                'index': 0,
                'function': {'name': 'search', 'arguments': 'ge":1}'},
              },
            ]),
            finish,
            metered,
            done,
          ]);
        }
        expect(req.body, isNot(contains('内部想法')));
        return events([
          {
            ...delta({'content': '已核'}),
            'usage': {...usage, 'completion_tokens': 1},
          },
          delta({'content': '对两笔。'}, 'stop'),
          metered,
          done,
        ]);
      };
      expect(await run(onDelta: parts.add), '已核对两笔。');
      expect(parts, ['正在核对', '', '已核', '对两笔。']);
      expect(executed, [
        {'page': 1},
        {'page': 2},
      ]);
      final total = (await fx.adapter.account()).today;
      expect(
        (total.requests, total.input, total.output, total.unconfirmed),
        (2, 20, 8, 0),
      );
    });

    test('返回普通 JSON 时同一请求仍可安全完成，无用量保留待核实', () async {
      final parts = <String>[];
      fx.intercept = (req) async => fx.requests.length == 1
          ? _answer(calls: [_call('c1', '{"page":1}')])
          : events([
              delta({'content': '有结果'}, 'stop'),
              done,
            ]);
      expect(await run(onDelta: parts.add), '有结果');
      expect(executed, hasLength(1));
      expect(fx.requests, hasLength(2));
      final total = (await fx.adapter.account()).today;
      expect(
        (total.requests, total.input, total.output, total.unconfirmed),
        (2, 10, 4, 1),
      );
    });

    test('截断、损坏、缺参数、错误结束原因及空回复都不执行工具或自动重试', () async {
      final samples = <List<Object>>[
        [first],
        [first, finish, metered],
        [first, done],
        [first, '{malformed', finish, done],
        [first, delta({}, 'length'), done],
        [first, delta({}, 'stop'), done],
        [first, finish, first, done],
        [
          first,
          calls([
            {'index': 1, ..._call('c2', '')},
          ]),
          finish,
          done,
        ],
        [
          first,
          calls([
            {'index': 1, ..._call('c1', '{"page":2}')},
          ]),
          finish,
          done,
        ],
        [
          first,
          calls([
            {'index': 0, ..._call('c2', '{"page":2}')},
          ]),
          finish,
          done,
        ],
        [
          first,
          calls([
            {'index': 1, ..._call('c2', '{"page":')},
          ]),
          finish,
          done,
        ],
        [
          delta({'reasoning_content': '一句推理'}, 'stop'),
          done,
        ],
        [
          delta({'content': '  '}, 'stop'),
          done,
        ],
      ];
      for (final (i, sample) in samples.indexed) {
        fx.intercept = (req) async => events(sample);
        await expectLater(run(onDelta: (_) {}), rejected, reason: '第 $i 组');
        expect(executed, isEmpty);
        expect(fx.requests, hasLength(i + 1));
      }
      final total = (await fx.adapter.account()).today;
      expect(total.unconfirmed, samples.length - 1);
      expect(total.output, 4);
    });

    test('分片中的密钥不能流向回复或工具', () async {
      final parts = <String>[];
      fx.intercept = (req) async => events([
        delta({'content': '正文${key.substring(0, 7)}'}),
        delta({'content': key.substring(7)}, 'stop'),
        done,
      ]);
      await expectLater(run(onDelta: parts.add), rejected);
      expect(parts.join(), '正文');
      expect(executed, isEmpty);
    });

    test('收到首段即停止不接收后续工具', () async {
      fx.intercept = (req) async => events([
        delta({'content': '第一句'}),
        first,
        finish,
        done,
      ]);
      final parts = <String>[];
      await expectLater(
        run(
          onDelta: (text) {
            parts.add(text);
            if (!stop.isCompleted) stop.complete();
          },
        ),
        rejected,
      );
      await Future<void>.delayed(Duration.zero);
      expect(parts, ['第一句']);
      expect(executed, isEmpty);
      expect(fx.requests, hasLength(1));
    });
  });
}
