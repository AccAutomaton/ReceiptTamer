import 'dart:convert';
import 'dart:io';

import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';

class MemoryChat extends ChatHistory {
  MemoryChat([this.seed = const []]) : super(AssistantJournal());
  @override
  ChatHistory forTurn(void Function(Object?) check) => this;
  final List<ChatEntry> seed;
  @override
  Future<ChatAgentStorage?> agentStorage() async => null;
  late final rows = [...seed];
  final reads = <({int? before, DateTime? day})>[];
  DateTime _day(ChatEntry row) =>
      DateTime(row.time.year, row.time.month, row.time.day);

  @override
  Future<List<ChatEntry>> load({int? before, DateTime? day}) async {
    reads.add((before: before, day: day));
    return rows.reversed
        .where(
          (row) =>
              (before == null || row.id < before) &&
              (day == null || _day(row) == day),
        )
        .take(ChatHistory.pageSize)
        .toList()
        .reversed
        .toList();
  }

  @override
  Future<List<DateTime>> days() async =>
      rows.map(_day).toSet().toList()..sort();

  @override
  Future<DateTime?> lastConversationTime() async =>
      rows.reversed.where((e) => !e.boundary).firstOrNull?.time;

  @override
  Future<List<ChatEntry>> context() async => rows
      .skip(rows.lastIndexWhere((e) => e.kind == 'clear') + 1)
      .where((e) => e.kind != 'error')
      .toList();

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
  Future<ChatRewindPreview> previewRewind(int from) async {
    final tail = rows.where((row) => row.id >= from);
    return (
      count: tail.length,
      lastId: tail.last.id,
      writes: [
        for (final row in tail)
          if (row.hasLedgerChange) row.body,
      ],
    );
  }

  @override
  Future<void> rewind(ChatEntry point, int lastId) async {
    if (rows.last.id != lastId) throw const JournalConflict('新消息');
    rows.removeWhere((e) => e.id >= point.id);
  }
}

class ChatModel extends DeepSeekAdapter {
  @override
  Future<void Function(Object?)> chatContentGuard(String id) async => (_) {};
  String? connection = 'test';
  ModelProviderConfig provider = const ModelProviderConfig();

  void selectModel(ModelProviderConfig value) {
    provider = value;
    notifyListeners();
  }

  final requests = <List<Map<String, Object?>>>[];
  final offered = <Set<String>>[];
  final summaries = <ChatData>[];
  String? summaryText = '已核对过前面的单据';
  final replies = <ChatData>[];
  Future<ChatData> Function(void Function(ChatData))? stream;
  int _sequence = 0;
  void batch(List<(String, ChatData)> calls) {
    final sequence = _sequence++;
    replies.add({
      'tool_calls': [
        for (final (i, (name, args)) in calls.indexed)
          {
            'type': 'function',
            'id': 'call_${sequence}_$i',
            'function': {'name': name, 'arguments': jsonEncode(args)},
          },
      ],
    });
  }

  @override
  Future<DeepSeekAccount> account() async =>
      DeepSeekAccount(connectionId: connection, provider: provider);
  @override
  Future<ChatData> sendAgentRequest(
    String id,
    ChatData body,
    Future<void> cancelSignal, {
    bool summary = false,
    void Function(ChatData)? emit,
  }) async {
    final messages = (body['messages'] as List).cast<Map<String, Object?>>();
    if (summary) {
      summaries.add(body);
      if (summaryText == null) throw const DeepSeekException('摘要请求失败');
      return fakeCompletion({'content': summaryText});
    }
    offered.add({
      for (final item in body['tools'] as List? ?? [])
        item['function']['name'] as String,
    });
    requests.add(messages);
    if (emit != null && stream != null) return stream!(emit);
    return fakeCompletion(
      replies.isEmpty ? {'content': '已完成'} : replies.removeAt(0),
    );
  }
}

ChatData fakeCompletion(ChatData message) => {
  'choices': [
    {
      'finish_reason': message.containsKey('tool_calls')
          ? 'tool_calls'
          : 'stop',
      'message': message,
    },
  ],
};
