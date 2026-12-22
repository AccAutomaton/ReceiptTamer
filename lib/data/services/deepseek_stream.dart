part of 'deepseek_adapter.dart';

/// Guard the wire framing before the native OpenAI decoder. In 3.0 a bad
/// JSON line can be skipped and EOF can complete a tool with missing arguments.
/// The SDK still assembles all text, function names, arguments and usage.
class _OpenAIFrames {
  _OpenAIFrames(this.key, this.emit);

  final String key;
  final void Function(Map<String, dynamic>) emit;
  final _calls = <int, _CallShape>{};
  String? _finish;
  bool _hasText = false;
  String _pending = '';
  Object? _latestUsage;
  Object? get confirmedUsage => _finish == null ? null : _latestUsage;

  static const _invalid = DeepSeekAdapter._invalid;

  Future<Map<String, dynamic>> read(http.StreamedResponse response) async {
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    StringBuffer? json;
    var streaming = false;
    await for (final line in lines) {
      if (json != null) {
        json.writeln(line);
        continue;
      }
      if (line.trim().isEmpty || line.startsWith(':')) continue;
      // Some compatible endpoints answer stream=true with a single JSON body.
      if (!streaming && line.trimLeft().startsWith('{')) {
        json = StringBuffer()..writeln(line);
        continue;
      }
      streaming = true;
      if (line.startsWith('id:') || line.startsWith('event:')) continue;
      if (!line.startsWith('data:')) throw _invalid;
      final payload = line.substring(5).trim();
      if (payload == '[DONE]') {
        if (_finish == 'stop') {
          if (_calls.isNotEmpty || !_hasText) throw _invalid;
        } else if (_finish == 'tool_calls') {
          if (_calls.isEmpty || _calls.values.any((c) => !c.complete)) {
            throw _invalid;
          }
        } else {
          throw _invalid;
        }
        if (_pending.isNotEmpty) emit({'content': _pending});
        return {'finish_reason': _finish, 'usage': _latestUsage};
      }
      final data = jsonDecode(payload);
      if (data is! Map<String, dynamic> || data['error'] != null) {
        throw _invalid;
      }
      _accept(data);
    }
    if (json != null) {
      final value = jsonDecode(json.toString());
      if (value is Map<String, dynamic> && value['choices'] is List) {
        return value;
      }
    }
    throw _invalid;
  }

  void _accept(Map<String, dynamic> data) {
    final choices = data['choices'];
    if (choices is! List || choices.length > 1) throw _invalid;
    final usage = data['usage'];
    if (usage != null) _latestUsage = _modelUsage(usage) == null ? null : usage;
    if (choices.isEmpty) return;
    final choice = choices.single;
    if (_finish != null || choice is! Map || (choice['index'] ?? 0) != 0) {
      throw _invalid;
    }
    final finish = choice['finish_reason'];
    if (finish != null && finish is! String) throw _invalid;
    _finish = finish;
    final delta = choice['delta'] ?? (finish != null ? const {} : null);
    if (delta is! Map ||
        delta['function_call'] != null ||
        (delta['role'] ?? 'assistant') != 'assistant' ||
        DeepSeekAdapter._containsKey(delta, key)) {
      throw _invalid;
    }
    final text = delta['content'];
    if (text != null && text is! String) throw _invalid;
    if (text is String && text.isNotEmpty) {
      _hasText |= text.trim().isNotEmpty;
      final value = _pending + text;
      _pending = _checkSuffix(value, key);
      final length = value.length - _pending.length;
      if (length > 0) emit({'content': value.substring(0, length)});
    }
    final calls = delta['tool_calls'];
    if (calls == null) return;
    if (calls is! List) throw _invalid;
    final seen = <int>{};
    final parts = <Map<String, dynamic>>[];
    for (final call in calls) {
      if (call is! Map) throw _invalid;
      final index = call['index'];
      if (index is! int ||
          index < 0 ||
          index > _calls.length ||
          !seen.add(index)) {
        throw _invalid;
      }
      final shape = _calls.putIfAbsent(index, _CallShape.new);
      parts.add(shape.accept(index, call, key));
    }
    if (parts.isNotEmpty) emit({'tool_calls': parts});
  }

  // Hold only a possible prefix of the credential across deltas.
  static String _checkSuffix(String value, String key) {
    if (value.contains(key)) throw _invalid;
    if (!value.contains(key[0])) return '';
    for (var i = key.length - 1; i > 0; i--) {
      if (value.length >= i && value.endsWith(key.substring(0, i))) {
        return value.substring(value.length - i);
      }
    }
    return '';
  }
}

class _CallShape {
  String? _id;
  String _nameTail = '', _argsTail = '';
  bool _named = false, _arguments = false;
  bool get complete => _id != null && _named && _arguments;

  Map<String, dynamic> accept(int index, Map call, String key) {
    final id = call['id'], type = call['type'], fn = call['function'];
    if ((_id == null && (id is! String || id.isEmpty || type != 'function')) ||
        (_id != null && id != null && id != _id) ||
        (type != null && type != 'function') ||
        fn is! Map) {
      throw _OpenAIFrames._invalid;
    }
    _id ??= id;
    final name = fn['name'], args = fn['arguments'];
    if ((name != null && name is! String) ||
        (args != null && args is! String)) {
      throw _OpenAIFrames._invalid;
    }
    if (name is String && name.isNotEmpty) {
      _named = true;
      _nameTail = _OpenAIFrames._checkSuffix(_nameTail + name, key);
    }
    if (args is String && args.isNotEmpty) {
      _arguments = true;
      _argsTail = _OpenAIFrames._checkSuffix(_argsTail + args, key);
    }
    return {
      'index': index,
      'id': ?id,
      'type': ?type,
      'function': {'name': ?name, 'arguments': ?args},
    };
  }
}

typedef _AgentSend =
    Future<Map<String, dynamic>> Function(
      Map<String, dynamic> body,
      void Function(Map<String, dynamic>)? emit,
    );

/// Only publish a terminal chunk after the HTTP call has settled, the usage
/// ticket is accounted for and the connection still matches this run.
dio.ResponseBody _sdkStream(Map<String, dynamic> body, _AgentSend send) {
  late final StreamController<Uint8List> controller;
  void forward(Map<String, dynamic> delta, {String? finish, Object? usage}) {
    if (controller.isClosed || !controller.hasListener) return;
    final event = {
      'choices': [
        {'delta': delta, 'finish_reason': ?finish},
      ],
      'usage': ?_modelUsage(usage),
    };
    controller.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
  }

  controller = StreamController<Uint8List>(
    onListen: () async {
      try {
        final response = await send(body, forward);
        final delta = <String, dynamic>{};
        final String finish;
        if (response.containsKey('choices')) {
          final choice = _checkedChoice(response, agent: true);
          final message = choice['message'] as Map;
          finish = choice['finish_reason'];
          delta['content'] = message['content'];
          if (message['tool_calls'] case List calls) {
            delta['tool_calls'] = [
              for (final (index, call) in calls.indexed)
                {...call as Map, 'index': index},
            ];
          }
        } else {
          finish = response['finish_reason'] as String;
        }
        forward(delta, finish: finish, usage: response['usage']);
        // The wire terminator has already been verified. Closing normally
        // lets the SDK drain the finish chunk without cancelling its decoder.
      } catch (error) {
        controller.addError(
          error is DeepSeekException ? error : DeepSeekAdapter._invalid,
        );
      } finally {
        await controller.close();
      }
    },
  );
  return dio.ResponseBody(controller.stream, 200);
}
