import 'dart:async';
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:dio/dio.dart' show CancelToken;
import 'package:logging/logging.dart' as logging;
import 'package:uuid/uuid.dart';

import '../../data/services/deepseek_adapter.dart';

/// Registered by the application. Each call runs sequentially, including parallel batches.
class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.parameters,
    required this.call,
  });

  final String name;
  final String description;
  final Map<String, dynamic> parameters;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
}

const _invalid = DeepSeekException('模型返回的工具调用或回复不完整，请重试');
const _limit = DeepSeekException('本轮工具调用已达到上限，请分步继续');
const _cancelled = DeepSeekException('已停止');

bool validToolArguments(
  Map<String, dynamic> parameters,
  Map<String, dynamic> args,
) {
  final properties = parameters['properties'] ?? const {};
  final required = parameters['required'] ?? const [];
  if (parameters['type'] != 'object' ||
      properties is! Map ||
      required is! List ||
      !required.every(args.containsKey)) {
    return false;
  }
  for (final entry in args.entries) {
    final spec = properties[entry.key];
    final value = entry.value;
    if (spec is! Map ||
        (spec['enum'] is List && !spec['enum'].contains(value))) {
      return false;
    }
    switch (spec['type']) {
      case 'string':
        if (value is! String || value.trim().isEmpty) return false;
      case 'array':
        if (value is! List ||
            value.isEmpty ||
            !value.every((id) => id is int && id > 0)) {
          return false;
        }
      case 'integer':
        if (value is! int ||
            (spec['minimum'] != null && value < spec['minimum']) ||
            (spec['maximum'] != null && value > spec['maximum'])) {
          return false;
        }
      default:
        return false;
    }
  }
  return true;
}

class ReceiptAgent {
  const ReceiptAgent(
    this._adapter, {
    this.maxRequests = 32,
    this.maxCalls = 96,
  });
  final int maxRequests, maxCalls;
  final DeepSeekAdapter _adapter;

  Future<String> run({
    required String connectionId,
    required List<Map<String, String>> messages,
    required Future<void> cancelSignal,
    required List<AgentTool> tools,
    List<String> images = const [],
    core.AgentController? controller,
    core.LLMClient Function(core.LLMClient)? decorateClient,
  }) async {
    if (connectionId.isEmpty ||
        messages.isEmpty ||
        messages.last['role'] != 'user') {
      throw _invalid;
    }
    final account = await _adapter.account();
    if (!account.connected || account.connectionId != connectionId) {
      throw const DeepSeekException('模型已切换，请重新发送。');
    }
    final model = account.provider.model;
    final input = <core.LLMMessage>[];
    final system = <String>[];
    for (final message in messages) {
      final text = message['content'];
      if (text == null || text.trim().isEmpty) throw _invalid;
      switch (message['role']) {
        case 'system' when input.isEmpty:
          system.add(text);
        case 'user':
          input.add(core.UserMessage.text(text));
        case 'assistant':
          input.add(core.ModelMessage(model: model, textOutput: text));
        default:
          throw _invalid;
      }
    }

    // dart_agent_core 3.0 logs raw model output and tool arguments at INFO.
    // Turn off the SDK's named loggers before constructing it, not the app's
    // root logger. Do not re-enable them while another run could be active.
    logging.hierarchicalLoggingEnabled = true;
    for (final name in ['StatefulAgent', 'DefaultLoopDetector', 'planner']) {
      logging.Logger(name).level = logging.Level.OFF;
    }
    final token = CancelToken();
    final client = _AgentClient(
      _adapter,
      connectionId,
      token,
      cancelSignal,
      maxRequests,
      maxCalls,
      images,
    );
    for (final tool in tools) {
      if (tool.name.isEmpty || client.schemas.containsKey(tool.name)) {
        throw _invalid;
      }
      client.register(tool);
    }
    final state = core.AgentState(sessionId: const Uuid().v4());
    final agent = core.StatefulAgent(
      name: 'ReceiptTamer',
      client: decorateClient?.call(client) ?? client,
      controller: controller,
      state: state,
      systemPrompts: system,
      modelConfig: core.ModelConfig(model: model),
      withGeneralPrinciples: false,
      disableSubAgents: true,
      tools: client.schemas.values.toList(growable: false),
      maxTurns: maxRequests,
      maxTurnContinuations: 0,
      loopDetector: core.DefaultLoopDetector(state: state),
    );
    try {
      final replies = await Future.any([
        agent.run(input, useStream: false, cancelToken: token),
        cancelSignal.then<List<core.LLMMessage>>((_) {
          token.cancel();
          throw _cancelled;
        }),
      ]);
      if (token.isCancelled) throw _cancelled;
      if (replies.lastOrNull
          case core.ModelMessage(:final textOutput, :final functionCalls)
          when functionCalls.isEmpty &&
              textOutput != null &&
              textOutput.trim().isNotEmpty) {
        return textOutput;
      }
      throw _invalid;
    } on DeepSeekException {
      rethrow;
    } on core.AgentException catch (error) {
      if (token.isCancelled) throw _cancelled;
      if (error.error case DeepSeekException safe) throw safe;
      if (error.code == core.AgentExceptionCode.loopDetection) throw _limit;
      throw _invalid;
    } catch (_) {
      throw _invalid;
    }
  }
}

class _AgentClient implements core.LLMClient {
  _AgentClient(
    this.adapter,
    this.id,
    this.token,
    this.cancelSignal,
    this.maxRequests,
    this._maxCalls,
    this.images,
  );
  final int maxRequests, _maxCalls;
  final List<String> images;
  final DeepSeekAdapter adapter;
  final String id;
  final CancelToken token;
  final Future<void> cancelSignal;
  final schemas = <String, core.Tool>{};
  final _ids = <String>{};
  final _queries = <String>{};
  int _requests = 0;
  Future<void> _tail = Future.value();

  void register(AgentTool tool) {
    schemas[tool.name] = core.Tool(
      name: tool.name,
      description: tool.description,
      parameters:
          jsonDecode(jsonEncode(tool.parameters)) as Map<String, dynamic>,
      parameterMode: core.ToolParameterMode.object,
      executable: (Map<String, dynamic> args) => _execute(tool, args),
    );
  }

  // The SDK starts every call in a batch concurrently. Serialize access to
  // local references and ensure cancellation prevents queued lookups.
  Future<String> _execute(AgentTool tool, Map<String, dynamic> args) {
    final next = _tail.then((_) async {
      if (token.isCancelled) throw _cancelled;
      try {
        if ((await adapter.account()).connectionId != id || token.isCancelled) {
          throw _cancelled;
        }
        // Do not abandon an in-flight transaction on a timer.
        final result = await tool.call(args);
        if (token.isCancelled) throw _cancelled;
        return jsonEncode(result);
      } catch (_) {
        // The SDK normally passes thrown exceptions to the model verbatim.
        throw _invalid;
      }
    });
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<core.ModelMessage> generate(
    List<core.LLMMessage> messages, {
    List<core.Tool>? tools,
    core.ToolChoice? toolChoice,
    required core.ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async {
    if (token.isCancelled) throw _cancelled;
    if (++_requests > maxRequests) throw _limit;
    final wire = _wire(messages);
    if (images.isNotEmpty) {
      final last = wire.lastWhere((m) => m['role'] == 'user');
      last['content'] = [
        {'type': 'text', 'text': last['content']},
        for (final image in images)
          {
            'type': 'image_url',
            'image_url': {'url': image},
          },
      ];
    }
    final message = await adapter.agentTurn(
      connectionId: id,
      messages: wire,
      functions: [
        for (final tool in schemas.values)
          {
            'name': tool.name,
            'description': tool.description,
            'parameters': tool.parameters,
          },
      ],
      cancelSignal: cancelSignal,
    );
    if (token.isCancelled) throw _cancelled;
    final calls = message['tool_calls'];
    if (calls == null) {
      final content = message['content'];
      if (content is! String || content.trim().isEmpty) throw _invalid;
      return core.ModelMessage(
        model: modelConfig.model,
        textOutput: content,
        stopReason: 'stop',
      );
    }
    if (calls is! List || calls.isEmpty) throw _invalid;
    final text = message['content'];
    if (text != null && text is! String) throw _invalid;
    if (_requests == maxRequests || _ids.length + calls.length > _maxCalls) {
      throw _limit;
    }
    // Validate the entire batch before the SDK can execute its first call.
    return core.ModelMessage(
      model: modelConfig.model,
      textOutput: text as String?,
      functionCalls: [for (final call in calls) _validate(call)],
      stopReason: 'tool_calls',
    );
  }

  core.FunctionCall _validate(Object? call) {
    if (call is! Map || call['type'] != 'function') throw _invalid;
    final callId = call['id'];
    final function = call['function'];
    if (callId is! String ||
        !RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(callId) ||
        !_ids.add(callId) ||
        function is! Map) {
      throw _invalid;
    }
    final tool = schemas[function['name']];
    final args = function['arguments'];
    if (tool == null || args is! String || args.length > 32768) throw _invalid;
    final Object? decoded;
    try {
      decoded = jsonDecode(args);
    } on FormatException {
      throw _invalid;
    }
    if (decoded is! Map<String, dynamic> ||
        !validToolArguments(tool.parameters, decoded)) {
      throw _invalid;
    }
    final keys = decoded.keys.toList()..sort();
    final signature = jsonEncode([
      tool.name,
      {for (final k in keys) k: decoded[k]},
    ]);
    if (const {
      'add_order',
      'add_invoice',
      'link_orders',
      'unlink_orders',
      'edit_record',
    }.contains(tool.name)) {
      _queries.clear();
    } else if (!_queries.add(signature)) {
      throw _limit;
    }
    return core.FunctionCall(id: callId, name: tool.name, arguments: args);
  }

  List<Map<String, Object?>> _wire(List<core.LLMMessage> history) {
    final messages = <Map<String, Object?>>[];
    for (final item in history) {
      switch (item) {
        case core.SystemMessage():
          messages.add({'role': 'system', 'content': item.content});
        case core.UserMessage():
          messages.add({
            'role': 'user',
            'content': (item.contents.single as core.TextPart).text,
          });
        case core.ModelMessage():
          messages.add({
            'role': 'assistant',
            'content': item.textOutput,
            if (item.functionCalls.isNotEmpty)
              'tool_calls': [
                for (final call in item.functionCalls)
                  {
                    'id': call.id,
                    'type': 'function',
                    'function': {
                      'name': call.name,
                      'arguments': call.arguments,
                    },
                  },
              ],
          });
        case core.FunctionExecutionResultMessage():
          for (final result in item.results) {
            if (result.isError) throw _invalid;
            messages.add({
              'role': 'tool',
              'tool_call_id': result.id,
              'content': (result.content.single as core.TextPart).text,
            });
          }
        default:
          throw _invalid;
      }
    }
    return messages;
  }

  // A partial or malformed stream must never dispatch local tools.
  @override
  Future<Stream<core.StreamingMessage>> stream(
    List<core.LLMMessage> messages, {
    List<core.Tool>? tools,
    core.ToolChoice? toolChoice,
    required core.ModelConfig modelConfig,
    bool? jsonOutput,
    CancelToken? cancelToken,
  }) async => throw _invalid;
}
