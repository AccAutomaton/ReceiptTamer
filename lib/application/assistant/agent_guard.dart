part of 'read_agent.dart';

/// The SDK also contributes tools (planner, skills and episodic memory).
/// Validate their actual schemas, including nested todo objects, on each call.
bool validToolArguments(
  Map<String, dynamic> schema,
  Map<String, dynamic> args,
) => schema['type'] == 'object' && _matches(schema, args);

bool _matches(Object? schema, Object? value) {
  if (schema is! Map) return false;
  if (schema['enum'] case final List allowed when !allowed.contains(value)) {
    return false;
  }
  switch (schema['type']) {
    case 'object':
      final properties = schema['properties'] ?? const {};
      final required = schema['required'] ?? const [];
      return value is Map<String, dynamic> &&
          properties is Map &&
          required is List &&
          required.every(value.containsKey) &&
          value.entries.every(
            (entry) => _matches(properties[entry.key], entry.value),
          );
    case 'array':
      return value is List &&
          value.length >= (schema['minItems'] ?? 0) &&
          (schema['maxItems'] == null || value.length <= schema['maxItems']) &&
          (schema['uniqueItems'] != true ||
              value.toSet().length == value.length) &&
          value.every((item) => _matches(schema['items'], item));
    case 'integer':
    case 'number':
      return value is num &&
          value.isFinite &&
          (schema['type'] != 'integer' || value is int) &&
          (schema['minimum'] == null || value >= schema['minimum']) &&
          (schema['maximum'] == null || value <= schema['maximum']);
    case 'string':
      return value is String &&
          value.trim().isNotEmpty &&
          (schema['maxLength'] == null || value.length <= schema['maxLength']);
    case 'boolean':
      return value is bool;
    default:
      return false;
  }
}

class _TurnGuard extends core.AgentHook {
  _TurnGuard(
    this.owner,
    this.id,
    this.token,
    this.images,
    this.isCurrent,
    this.capacity,
  );
  final int? capacity;
  final Future<bool> Function()? isCurrent;
  final ReceiptAgent owner;
  final String id;
  final CancelToken token;
  final RequestImages? images;
  final _ids = <String>{};
  final _queries = <String>{};
  int _requests = 0;
  Future<void> _tail = Future.value();
  static final _callId = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');
  static const _writes = {
    'add_order',
    'add_invoice',
    'link_orders',
    'unlink_orders',
    'edit_record',
    'remember',
    'forget',
    'activate_skills',
    'deactivate_skills',
  };

  /// Bind a fresh queue for this run. The SDK invokes a batch via Future.wait.
  /// Keep real transactions in declaration order, including intervening reads.
  core.Tool bind(core.Tool tool) {
    if (tool.executable == null ||
        tool.parameterMode != core.ToolParameterMode.object) {
      throw _invalid;
    }
    return core.Tool(
      name: tool.name,
      description: tool.description,
      parameters: tool.parameters,
      parameterMode: core.ToolParameterMode.object,
      executable: (Map<String, dynamic> args) {
        final next = _tail.then((_) async {
          if (token.isCancelled ||
              await isCurrent?.call() == false ||
              (await owner._adapter.account()).connectionId != id ||
              token.isCancelled) {
            throw _cancelled;
          }
          try {
            final result = await tool.executable!(args);
            if (token.isCancelled) throw _cancelled;
            return jsonEncode(result);
          } catch (_) {
            // The SDK otherwise puts the original exception into tool output.
            throw _invalid;
          }
        });
        _tail = next.then<void>((_) {}, onError: (Object _) {});
        return next;
      },
    );
  }

  @override
  Future<core.ModelCallHookResult> beforeModelCall(
    core.ModelCallHookContext context,
  ) async {
    if (token.isCancelled || await isCurrent?.call() == false) {
      return const core.ModelCallHookResult.abort(error: _cancelled);
    }
    if (++_requests > owner.maxRequests) {
      return const core.ModelCallHookResult.abort(error: _limit);
    }
    final request = _ReceiptCompressor.requestView(context.request, capacity);
    final unique = <String>{};
    for (final tool in request.tools) {
      if (tool.name.isEmpty || !unique.add(tool.name)) {
        return const core.ModelCallHookResult.abort(error: _invalid);
      }
    }
    final pending = images;
    if (pending == null || pending.length == 0) {
      return core.ModelCallHookResult.proceed(request: request);
    }
    // Request-local parts never enter AgentState or the transcript on disk.
    final messages = [...request.requestMessages];
    final index = messages.lastIndexWhere((m) => m is core.UserMessage);
    if (index < 0) return const core.ModelCallHookResult.abort(error: _invalid);
    final user = messages[index] as core.UserMessage;
    messages[index] = core.UserMessage(
      [...user.contents, ...pending.take()],
      metadata: user.metadata,
      timestamp: user.timestamp,
    );
    return core.ModelCallHookResult.proceed(
      request: request.copyWith(requestMessages: messages),
    );
  }

  @override
  core.ModelResponseHookResult afterModelCall(
    core.ModelResponseHookContext context,
  ) {
    final response = context.response;
    context.state.metadata['promptTokens'] = response.usage?.promptTokens ?? 0;
    final calls = response.functionCalls;
    if (token.isCancelled) {
      return const core.ModelResponseHookResult.abort(error: _cancelled);
    }
    if (calls.isEmpty) {
      if (response.stopReason != 'stop' ||
          (response.textOutput ?? '').trim().isEmpty) {
        return const core.ModelResponseHookResult.abort(error: _invalid);
      }
    } else {
      if (response.stopReason != 'tool_calls') {
        return const core.ModelResponseHookResult.abort(error: _invalid);
      }
      if (_requests >= owner.maxRequests ||
          _ids.length + calls.length > owner.maxCalls) {
        return const core.ModelResponseHookResult.abort(error: _limit);
      }
      final tools = {
        for (final tool in context.params.tools ?? const <core.Tool>[])
          tool.name: tool,
      };
      for (final call in calls) {
        final error = _validate(call, tools[call.name]);
        if (error != null) {
          return core.ModelResponseHookResult.abort(error: error);
        }
        if (call.name == 'activate_skills' ||
            call.name == 'deactivate_skills') {
          final names = jsonDecode(call.arguments)['skill_names'] as List;
          final available = {
            for (final skill in context.agent.skills ?? const <core.Skill>[])
              skill.name,
          };
          if (names.isEmpty || !names.every(available.contains)) {
            return const core.ModelResponseHookResult.abort(error: _invalid);
          }
        }
      }
    }
    return core.ModelResponseHookResult.proceed(response);
  }

  DeepSeekException? _validate(core.FunctionCall call, core.Tool? tool) {
    if (tool?.executable == null ||
        !_callId.hasMatch(call.id) ||
        !_ids.add(call.id) ||
        call.arguments.length > 32768) {
      return _invalid;
    }
    final Object? args;
    try {
      args = jsonDecode(call.arguments);
    } on FormatException {
      return _invalid;
    }
    if (args is! Map<String, dynamic> ||
        !validToolArguments(tool!.parameters, args)) {
      return _invalid;
    }
    if (call.name == 'retrieve_memory' &&
        ((args['offset'] ?? 0) < 0 ||
            (args['limit'] ?? 20) < 1 ||
            (args['limit'] ?? 20) > 20)) {
      return _invalid;
    }
    if (_writes.contains(call.name)) {
      _queries.clear();
    } else if (call.name != 'write_todos') {
      final keys = args.keys.toList()..sort();
      if (!_queries.add(
        jsonEncode([
          call.name,
          // Images live for one request only. A later step may need to
          // inspect one again or retry a file that exceeded the batch cap.
          if (call.name == 'read_attachment' && args['image'] == true)
            _requests,
          {for (final k in keys) k: args[k]},
        ]),
      )) {
        return _limit;
      }
    }
    return null;
  }

  @override
  core.ToolResultHookResult afterToolCall(core.ToolResultHookContext context) {
    if (token.isCancelled || context.result.isError) {
      return core.ToolResultHookResult.abort(
        error: token.isCancelled ? _cancelled : _invalid,
      );
    }
    return core.ToolResultHookResult.proceed(result: context.result);
  }

  // The final reply must be committed to the timeline before its cursor can
  // be saved. The SDK's finally callback also runs on failure and cancellation.
  @override
  core.StatePersistenceHookResult beforePersistState(
    core.StatePersistenceHookContext context,
  ) =>
      token.isCancelled ||
          context.runError != null ||
          context.reason == 'finally'
      ? const core.StatePersistenceHookResult.skip()
      : const core.StatePersistenceHookResult.proceed();
}
