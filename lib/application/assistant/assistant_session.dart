import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';

typedef AssistantTurn = ({String question, String answer});

/// One in-memory conversation. Attachments and ledger records are deliberately
/// absent from this API, including when the user authorizes recent context.
class AssistantSession extends ChangeNotifier {
  AssistantSession(this._adapter) {
    _adapter.addListener(refresh);
    unawaited(refresh());
  }

  final DeepSeekAdapter _adapter;
  final _turns = <AssistantTurn>[];
  String? _connectionId;
  String? _problem;
  String? _pending;
  int _refreshEpoch = 0;
  Completer<void>? _cancel;

  List<AssistantTurn> get turns => List.unmodifiable(_turns);
  String? get connectionId => _connectionId;
  String? get pending => _pending;
  String? get problem => _problem;
  int get contextCount => min(6, _turns.length);

  Future<void> refresh() async {
    final epoch = ++_refreshEpoch;
    final String? id;
    try {
      final account = await _adapter.account();
      id = account.connected ? account.connectionId : null;
    } catch (_) {
      if (epoch != _refreshEpoch) return;
      _resetConnection(null);
      _problem = '暂时无法读取连接。请检查 DeepSeek 设置。';
      notifyListeners();
      return;
    }
    if (epoch != _refreshEpoch || id == _connectionId) return;
    _resetConnection(id);
    notifyListeners();
  }

  void _resetConnection(String? id) {
    _cancelPending();
    _connectionId = id;
    _turns.clear();
    _problem = null;
  }

  /// The page captures [approvedConnection] before opening the disclosure.
  /// A credential change during the dialog or request invalidates that turn.
  Future<bool> send({
    required String approvedConnection,
    required String text,
    required bool includeContext,
  }) async {
    final question = text.trim();
    if (_pending != null || question.isEmpty) return false;
    if (approvedConnection != _connectionId) {
      _problem = '连接已更改，请重新确认发送。';
      notifyListeners();
      return false;
    }
    final messages = [
      {
        'role': 'system',
        'content':
            '你是 ReceiptTamer 的餐饮报销助手。用简明中文回答。你只能看到用户授权的对话文字。'
            '你不能访问账本或附件，不能执行查询、录入、关联或导出。请勿声称已执行这些操作。'
            '需要具体单据时，请提示用户在应用里核对。不要索取密钥。',
      },
      if (includeContext)
        for (final turn in _turns.skip(_turns.length - contextCount)) ...[
          {'role': 'user', 'content': turn.question},
          {'role': 'assistant', 'content': turn.answer},
        ],
      {'role': 'user', 'content': question},
    ];
    final cancel = _cancel = Completer<void>();
    _pending = question;
    _problem = null;
    notifyListeners();
    try {
      final answer = await _adapter.chat(
        connectionId: approvedConnection,
        messages: messages,
        consented: true,
        cancelSignal: cancel.future,
      );
      if (cancel.isCompleted) return false;
      if (answer.trim().isEmpty) {
        _problem = '没有收到完整回复。草稿已保留，请核对用量后再试。';
        return false;
      }
      _turns.add((question: question, answer: answer.trim()));
      return true;
    } on DeepSeekException catch (error) {
      if (!cancel.isCompleted) _problem = error.message;
    } catch (_) {
      if (!cancel.isCompleted) _problem = '暂时无法获取回复，草稿已保留。';
    } finally {
      if (!cancel.isCompleted) {
        _cancel = null;
        _pending = null;
        notifyListeners();
      }
    }
    return false;
  }

  void _cancelPending() {
    _cancel?.complete();
    _cancel = null;
    _pending = null;
  }

  void stop() {
    if (_pending == null) return;
    _cancelPending();
    _problem = '已停止等待，草稿已保留。已发出的请求仍可能计费。';
    notifyListeners();
  }

  void clear() {
    _cancelPending();
    _turns.clear();
    _problem = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _adapter.removeListener(refresh);
    _refreshEpoch++;
    _cancelPending();
    super.dispose();
  }
}
