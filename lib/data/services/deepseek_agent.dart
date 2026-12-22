part of 'deepseek_adapter.dart';

/// Keep the SDK's OpenAI codec, including dynamically injected tools, but run
/// transport through the same abortable, non-redirecting, metered HTTP path as
/// recognition. No credential or response body is attached to a Dio error.
core.OpenAIClient _openAIClient(
  ModelProviderConfig provider,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) send,
) {
  final client = dio.Dio();
  client.interceptors.add(
    dio.InterceptorsWrapper(
      onRequest: (options, handler) async {
        try {
          final body = options.data as Map<String, dynamic>;
          final data = await send(body);
          final choice = _checkedChoice(data, agent: true);
          final message = choice['message'] as Map;
          final usage = _modelUsage(data['usage']);
          handler.resolve(
            dio.Response(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{
                'choices': [
                  {
                    'finish_reason': choice['finish_reason'],
                    'message': {
                      'content': message['content'],
                      'tool_calls': ?message['tool_calls'],
                    },
                  },
                ],
                'usage': ?usage,
              },
            ),
          );
        } catch (error) {
          handler.reject(
            dio.DioException(
              requestOptions: options,
              error: error is DeepSeekException
                  ? error
                  : DeepSeekAdapter._invalid,
            ),
          );
        }
      },
    ),
  );
  return core.OpenAIClient(
    apiKey: '',
    baseUrl: provider.endpoint,
    client: client,
    maxRetries: 0,
    timeout: const Duration(seconds: 90),
  );
}

/// Check before the SDK can silently discard unsupported call types or retry
/// an empty completion. A missing finish reason is tolerated only by legacy OCR.
Map _checkedChoice(Map<String, dynamic> response, {required bool agent}) {
  final choices = response['choices'];
  if (choices is! List ||
      choices.isEmpty ||
      choices.first is! Map ||
      (agent && choices.length != 1)) {
    throw DeepSeekAdapter._invalid;
  }
  final choice = choices.first as Map;
  final message = choice['message'];
  if (message is! Map) throw DeepSeekAdapter._invalid;
  final reason = choice['finish_reason'];
  final calls = message['tool_calls'];
  final text = message['content'];
  if (agent && reason == 'tool_calls') {
    if ((text != null && text is! String) ||
        calls is! List ||
        calls.isEmpty ||
        calls.any(
          (call) =>
              call is! Map ||
              call['type'] != 'function' ||
              call['id'] is! String ||
              call['function'] is! Map ||
              call['function']['name'] is! String ||
              call['function']['arguments'] is! String,
        )) {
      throw DeepSeekAdapter._invalid;
    }
  } else if ((reason != 'stop' && (agent || reason != null)) ||
      (calls != null && (calls is! List || calls.isNotEmpty)) ||
      text is! String ||
      text.trim().isEmpty) {
    throw DeepSeekAdapter._invalid;
  }
  return choice;
}

/// The billing log consumes raw provider usage separately. Only verified
/// numeric counts enter the SDK state (and subsequently local snapshots).
Map<String, dynamic>? _modelUsage(Object? raw) {
  if (raw is! Map) return null;
  final input = raw['prompt_tokens'], output = raw['completion_tokens'];
  if (input is! int || input < 0 || output is! int || output < 0) return null;
  final details = raw['prompt_tokens_details'];
  final cached =
      raw['prompt_cache_hit_tokens'] ??
      (details is Map ? details['cached_tokens'] : null);
  return {
    'prompt_tokens': input,
    'completion_tokens': output,
    'total_tokens': input + output,
    if (cached is int && cached >= 0 && cached <= input)
      'prompt_tokens_details': {'cached_tokens': cached},
  };
}
