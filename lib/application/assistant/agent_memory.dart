part of 'read_agent.dart';

/// The framework runs this before each model call. Only compress completed
/// turns. Keep the newest request, all its tool pairs and recent turns intact.
class _ReceiptCompressor implements core.ContextCompressor {
  _ReceiptCompressor(
    this.guard,
    this.account,
    this.cancelSignal,
    this.progress,
    this.publish,
  );
  final _TurnGuard guard;
  final DeepSeekAccount account;
  final Future<void> cancelSignal;
  final void Function(bool)? progress;
  final Future<bool> Function(core.AgentState, int) publish;
  bool _attempted = false;

  @override
  Future<void> compress(core.AgentState state) async {
    if (_attempted ||
        guard.token.isCancelled ||
        guard._requests + 1 >= guard.owner.maxRequests) {
      return;
    }
    final messages = state.history.messages;
    final starts = <int>[
      for (final (i, m) in messages.indexed)
        if (m is core.UserMessage && m.metadata?['entry'] is int) i,
    ];
    if (starts.length < 2) return;
    final capacity = account.contextTokens;
    final previous = state.metadata['promptTokens'] as int? ?? 0;
    final target = capacity == null ? 16000 : capacity * 65 ~/ 100;
    final size = messages.fold<int>(0, (total, m) => total + _messageChars(m));
    final incoming =
        _messageChars(messages[starts.last]) +
        (guard.images?.length ?? 0) * 1000;
    final pressure = previous + incoming >= target || size >= target * 2;
    // Providers without published limits or usage still need a bounded path.
    final fallback =
        (capacity == null || previous == 0) &&
        (starts.length > 16 || size >= 24000);
    if (!pressure && !fallback) return;
    final oldTurns = starts.length - 1;
    final keep = pressure
        ? (oldTurns ~/ 2).clamp(0, 4)
        : (oldTurns > 4 ? 4 : 0);
    // The SDK requires three messages to summarize. One long Q/A can
    // otherwise prevent compression even when a second full turn exists.
    var split = starts[oldTurns - keep];
    if (split < 3) split = starts.last;
    if (split < 3) return;
    final firstKept = messages[split] as core.UserMessage;
    final through = (firstKept.metadata!['entry'] as int) - 1;
    if (await guard.isCurrent?.call() == false || guard.token.isCancelled) {
      return;
    }
    _attempted = true;
    progress?.call(true);
    try {
      // Use a working copy so a failed summary or rolled-back SQLite write
      // leaves both the framework's history and the visible timeline intact.
      final previousHistory = state.history;
      final working = core.AgentState(
        sessionId: state.sessionId,
        history: core.AgentMessageHistory(
          messages: [...messages],
          episodicMemories: [...previousHistory.episodicMemories],
        ),
        // 3.0.0 requires a nonempty usage list even for threshold zero.
        // This sentinel exists only on the throwaway working state.
        usages: [state.usages.lastOrNull ?? core.ModelUsage()],
      );
      final client = guard.owner._adapter.agentClient(
        guard.id,
        account.provider,
        cancelSignal,
        summary: true,
      );
      final compressor = core.LLMBasedContextCompressor(
        client: client,
        modelConfig: core.ModelConfig(model: account.provider.model),
        totalTokenThreshold: 0,
        keepRecentMessageSize: messages.length - split,
      );
      guard._requests++;
      await compressor.compress(working);
      if (guard.token.isCancelled ||
          working.history.episodicMemories.length ==
              previousHistory.episodicMemories.length) {
        return;
      }
      state.history = working.history;
      var committed = false;
      try {
        committed = await publish(state, through);
      } finally {
        if (!committed) state.history = previousHistory;
      }
    } catch (_) {
      // The main call rechecks ownership and cancellation. No retries or
      // speculative compression marker if the provider refused the summary.
    } finally {
      progress?.call(false);
    }
  }

  /// Limit a single request if the provider could not summarize a very long
  /// history. Drop complete old turns from this view only, never a pending
  /// tool pair or the current request. Nothing is deleted from AgentState.
  static core.ModelCallRequest requestView(
    core.ModelCallRequest request,
    int? capacity,
  ) {
    final messages = request.requestMessages;
    final limit = capacity == null ? 64000 : capacity * 2;
    var used = 0, start = messages.length;
    for (var i = messages.length - 1; i >= 0; i--) {
      final message = messages[i];
      used += _messageChars(message);
      if (used > limit && start < messages.length) {
        // The framework may have put temporary reminders just before the user.
        if (start > 0 && messages[start - 1] is core.UserMessage) start--;
        return request.copyWith(
          requestMessages: [
            core.ModelMessage(
              model: request.modelConfig.model,
              textOutput: '较早的记录没有完整带入本轮。请按需核对账本和附件，无法确定时询问用户。',
            ),
            ...messages.skip(start),
          ],
        );
      }
      if (message is core.UserMessage && message.metadata?['entry'] is int) {
        start = i;
      }
    }
    return request;
  }

  static int _messageChars(core.LLMMessage item) => switch (item) {
    core.UserMessage(:final contents) =>
      contents.whereType<core.TextPart>().fold(0, (n, p) => n + p.text.length),
    core.ModelMessage(:final textOutput, :final functionCalls) =>
      (textOutput?.length ?? 0) +
          functionCalls.fold<int>(0, (n, c) => n + c.arguments.length),
    core.FunctionExecutionResultMessage(:final results) =>
      results
          .expand((r) => r.content)
          .whereType<core.TextPart>()
          .fold(0, (n, p) => n + p.text.length),
    _ => 0,
  };
}
