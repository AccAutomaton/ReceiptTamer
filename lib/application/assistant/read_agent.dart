import 'dart:async';
import 'dart:convert';

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:logging/logging.dart' as logging;

import '../../data/services/deepseek_adapter.dart';
import 'request_images.dart';

part 'agent_guard.dart';
part 'agent_memory.dart';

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
    required List<core.LLMMessage> input,
    List<String> system = const [],
    core.AgentState? state,
    Future<void> Function(core.AgentState)? checkpoint,
    Future<bool> Function()? isCurrent,
    void Function(bool)? onCompressing,
    void Function(String)? onDelta,
    Future<bool> Function(core.AgentState, int)? onCompressed,
    required Future<void> cancelSignal,
    required List<core.Tool> tools,
    List<core.AgentHook> hooks = const [],
    List<core.Skill> skills = const [],
    core.PlanMode? planMode,
    RequestImages? images,
    core.AgentController? controller,
    core.LLMClient Function(core.LLMClient)? decorateClient,
  }) async {
    if (connectionId.isEmpty ||
        input.isEmpty ||
        input.last is! core.UserMessage) {
      throw _invalid;
    }
    final account = await _adapter.account();
    if (!account.connected || account.connectionId != connectionId) {
      throw const DeepSeekException('模型已切换，请重新发送。');
    }
    final model = account.provider.model;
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
    final guard = _TurnGuard(
      this,
      connectionId,
      token,
      images,
      isCurrent,
      account.contextTokens,
    );
    state ??= core.AgentState.empty();
    final agent = core.StatefulAgent(
      name: 'ReceiptTamer',
      client: decorateClient?.call(client) ?? client,
      controller: controller,
      state: state,
      systemPrompts: system,
      autoSaveStateFunc: checkpoint,
      compressor: onCompressed == null
          ? null
          : _ReceiptCompressor(
              guard,
              account,
              cancelSignal,
              onCompressing,
              onCompressed,
            ),
      modelConfig: core.ModelConfig(model: model),
      withGeneralPrinciples: false,
      disableSubAgents: true,
      tools: tools.map(guard.bind).toList(growable: false),
      hooks: [guard, ...hooks],
      skills: skills,
      planMode: planMode,
      maxTurns: maxRequests,
      maxTurnContinuations: 0,
      loopDetector: core.DefaultLoopDetector(state: state),
    );
    Future<core.ModelMessage?> execute() async {
      core.ModelMessage? last;
      await for (final event in agent.runStream(
        input,
        useStream: onDelta != null,
        cancelToken: token,
      )) {
        if (token.isCancelled) throw _cancelled;
        switch (event.eventType) {
          case core.StreamingEventType.modelChunkMessage:
            final chunk = event.data as core.ModelMessage;
            final text = chunk.textOutput;
            if (text != null && text.isNotEmpty) onDelta?.call(text);
          case core.StreamingEventType.fullModelMessage:
            last = event.data as core.ModelMessage;
            if (last.functionCalls.isNotEmpty) onDelta?.call('');
          case core.StreamingEventType.modelRetrying:
            onDelta?.call('');
          default:
            break;
        }
      }
      return last;
    }

    try {
      final reply = await Future.any([
        execute(),
        cancelSignal.then<core.ModelMessage?>((_) {
          token.cancel();
          throw _cancelled;
        }),
      ]);
      if (token.isCancelled) throw _cancelled;
      if (reply case core.ModelMessage(:final textOutput, :final functionCalls)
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
