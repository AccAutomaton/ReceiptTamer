import 'package:shared_preferences/shared_preferences.dart';

/// An old domain-wide grant never authorizes a new credential or a new
/// content type. Chat permissions are managed separately by the assistant.
class AiUseDisclosureService {
  String _key(String id, bool image) =>
      'deepseek.recognition.v2.$id.${image ? 'image' : 'text'}';

  Future<bool> hasRecognitionConsent(
    String connectionId, {
    required bool image,
  }) async {
    if (connectionId.trim().isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(connectionId, image)) == true;
  }

  Future<void> rememberRecognitionConsent(
    String connectionId, {
    required bool image,
  }) async {
    if (connectionId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_key(connectionId, image), true)) {
      await prefs.remove(_key(connectionId, image));
      throw StateError('无法保存识别授权');
    }
  }

  Future<void> revokeRecognitionConsent(String connectionId) async {
    final prefs = await SharedPreferences.getInstance();
    for (final image in [true, false]) {
      if (!await prefs.remove(_key(connectionId, image))) {
        throw StateError('无法清除识别授权');
      }
    }
  }
}
