part of 'harness_tools.dart';

/// Only expose the business meaning of SDK events. The native tool result
/// still travels through the SDK with its original call ID.
class NativeActions extends core.AgentHook {
  NativeActions(this.tools, {this.storage});
  final HarnessTools tools;
  final ChatAgentStorage? storage;

  static const titles = {
    'retrieve_memory': '查找之前的对话',
    'activate_skills': '正在核对开票与订单',
    'deactivate_skills': '正在整理核对结果',
    'write_todos': '正在安排步骤',
  };

  @override
  Future<core.ToolCallHookResult> beforeToolCall(
    core.ToolCallHookContext context,
  ) async {
    final name = context.call.name;
    final title = titles[name];
    if (title != null && !tools.cancelled()) {
      final args = jsonDecode(context.call.arguments) as ChatData;
      tools.history.checkContent?.call(args);
      tools._logSink(
        'I',
        LogConfig.moduleLlm,
        '助手调用 $name，参数 ${jsonEncode(HarnessTools._logArgs(args))}',
      );
      tools.progress(title);
      if (name == 'retrieve_memory') {
        await storage?.restoreEpisode(context.state, args['snapshot_id']);
      }
    }
    return core.ToolCallHookResult.proceed(context.call);
  }

  @override
  Future<core.ToolResultHookResult> afterToolCall(
    core.ToolResultHookContext context,
  ) async {
    final result = context.result;
    if (result.name == 'write_todos' && !tools.cancelled()) {
      tools.progress(null);
    }
    if ((result.name == 'remember' || result.name == 'forget') &&
        !tools.cancelled()) {
      await tools.history.applyPreferences(context.state);
    }
    if (result.name == 'retrieve_memory' && !tools.cancelled()) {
      final args = jsonDecode(result.arguments) as ChatData;
      final memory = context.state.history.episodicMemories
          .where((m) => m.id == args['snapshot_id'])
          .firstOrNull;
      final offset = args['offset'] as int? ?? 0;
      final limit = args['limit'] as int? ?? 20;
      final messages = memory?.messages ?? const <core.LLMMessage>[];
      final rows = <ChatData>[
        for (final m in messages.skip(offset).take(limit)) ?_preview(m),
      ];
      final entry = await tools.history.append(
        'tool',
        messages.isEmpty ? '未找到之前的对话' : '查找之前的对话 · ${rows.length} 条',
        {
          'tool': result.name,
          'args': {'offset': offset, 'limit': limit},
          'result': {
            'records': rows,
            if (messages.isEmpty) 'error': '这段对话已不可用',
          },
        },
      );
      tools.onEntry(entry);
      tools.progress(null);
    }
    return core.ToolResultHookResult.proceed(result: result);
  }

  static ChatData? _preview(core.LLMMessage message) {
    final String title, text;
    switch (message) {
      case core.UserMessage():
        if (message.metadata?['context_compression_reminder'] == true) {
          return null;
        }
        title = '我';
        text = message.contents
            .whereType<core.TextPart>()
            .map((p) => p.text)
            .join(' ')
            .split('\n{"file_id"')
            .first
            .replaceFirst(RegExp(r'^\[\d{4}-\d\d-\d\d\]\s*'), '');
      case core.ModelMessage():
        if (message.functionCalls.isNotEmpty ||
            message.textOutput ==
                'Got it. Thanks for the additional context!') {
          return null;
        }
        title = '助手';
        text = (message.textOutput ?? '').split('\n{"tool"').first;
      case core.FunctionExecutionResultMessage():
        title = '操作';
        text = message.results
            .map((r) => HarnessTools.titles[r.name] ?? titles[r.name] ?? '已处理')
            .join('、');
      default:
        return null;
    }
    final value = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    return {
      'label': title,
      'text': value.isEmpty
          ? '附件'
          : value.length > 120
          ? '${value.substring(0, 120)}…'
          : value,
    };
  }
}
