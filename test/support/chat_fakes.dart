import 'dart:io';

import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';

class MemoryChat extends ChatHistory {
  MemoryChat([this.seed = const []]) : super(AssistantJournal());
  final List<ChatEntry> seed;
  late final rows = [...seed];
  @override
  Future<List<ChatEntry>> load() async => [...rows];
  @override
  Future<Directory> attachmentFolder() async => Directory.systemTemp;
  @override
  Future<ChatEntry> append(
    String kind,
    String body, [
    ChatData data = const {},
  ]) async {
    final entry = ChatEntry(rows.length + 1, DateTime.now(), kind, body, data);
    rows.add(entry);
    return entry;
  }

  @override
  Future<void> rewind(ChatEntry point, int lastId) async {
    if (rows.last.id != lastId) throw const JournalConflict('新消息');
    rows.removeWhere((e) => e.id >= point.id);
  }
}

class ChatModel extends DeepSeekAdapter {
  String? connection = 'test';
  ModelProviderConfig provider = const ModelProviderConfig();

  void selectModel(ModelProviderConfig value) {
    provider = value;
    notifyListeners();
  }

  final requests = <List<Map<String, Object?>>>[];
  final replies = <ChatData>[];
  @override
  Future<DeepSeekAccount> account() async =>
      DeepSeekAccount(connectionId: connection, provider: provider);
  @override
  Future<ChatData> agentTurn({
    required String connectionId,
    required List<Map<String, Object?>> messages,
    required List<ChatData> functions,
    required Future<void> cancelSignal,
  }) async {
    requests.add(messages);
    return replies.isEmpty ? {'content': '已完成'} : replies.removeAt(0);
  }
}
