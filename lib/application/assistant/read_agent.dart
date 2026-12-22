import 'dart:async';
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:logging/logging.dart' as logging;
import 'package:uuid/uuid.dart';

import '../../data/services/deepseek_adapter.dart';

part 'agent_guard.dart';

const _invalid = DeepSeekException('模型返回的工具调用或回复不完整，请重试');
const _limit = DeepSeekException('本轮工具调用已达到上限，请分步继续');
const _cancelled = DeepSeekException('已停止');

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
    required List<core.Tool> tools,
    core.PlanMode? planMode,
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
    for (final name in [
      'StatefulAgent',
      'DefaultLoopDetector',
      'planner',
      'Skill',
      'OpenAIClient',
      'LLMBasedContextCompressor',
    ]) {
      logging.Logger(name).level = logging.Level.OFF;
    }
    final token = CancelToken();
    final client = _adapter.agentClient(
      connectionId,
      account.provider,
      cancelSignal,
    );
    final guard = _TurnGuard(this, connectionId, token, images);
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
      tools: tools.map(guard.bind).toList(growable: false),
      hooks: [guard],
      planMode: planMode,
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
      if (error.error case DioException(error: DeepSeekException safe)) {
        throw safe;
      }
      if (error.code == core.AgentExceptionCode.loopDetection) throw _limit;
      throw _invalid;
    } catch (_) {
      throw _invalid;
    }
  }
}
