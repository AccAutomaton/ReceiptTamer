import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/progress_bridge.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';

class _Bridge implements ProgressBridge {
  final sent = <(String, int, int, String, int, bool)>[];
  final dismissed = <String>[];
  late void Function(String, int, String) act;
  bool permitted = true;
  bool allowOnRequest = false;
  @override
  Future<bool> permission({bool request = false}) async {
    if (request) {
      permissionRequests++;
      if (allowOnRequest) permitted = true;
    }
    return permitted;
  }

  int permissionRequests = 0;
  @override
  Future<void> clear() async {
    sent.clear();
  }

  @override
  Future<void> dismiss(String id, int generation) async {
    dismissed.add(id);
  }

  @override
  Future<void> listen(void Function(String, int, String) callback) async {
    act = callback;
  }

  @override
  Future<void> publish({
    required String id,
    required int generation,
    required int sequence,
    required String phase,
    required int done,
    required int total,
    bool fileWork = false,
    bool promote = false,
  }) async {
    sent.add((id, generation, sequence, phase, done, promote));
  }
}

class _Reader extends IntakeReader {
  final entered = Completer<void>();
  final release = Completer<void>();
  int reads = 0;
  @override
  Future<IntakeDraft> read(AssistantAttachment file) async {
    reads++;
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return IntakeDraft(
      path: file.path,
      isInvoice: false,
      hash: await intakeDigest(file.path),
      name: '店',
    );
  }

  @override
  Future<List<IntakeDraft>> check(
    List<IntakeDraft> drafts, {
    bool Function()? stopped,
  }) async => [for (final d in drafts) d.copyWith(checked: true)];
}

class _Ledger extends AssistantJournal {
  int reads = 0;
  @override
  Future<List<LinkBatch>> pendingLinks() async {
    reads++;
    return [];
  }

  @override
  Future<LedgerSnapshot> snapshot() async =>
      const LedgerSnapshot('842ff87d-58ca-4018-adb1-22f9f812103f', 0);
  @override
  Future<List<JournalEntry>> history() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TaskHub hub;
  late _Bridge bridge;
  late _Reader reader;
  late Directory support;
  late List<AssistantAttachment> files;
  int opened = 0;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    support = await Directory.systemTemp.createTemp('rt_tasks_');
    reader = _Reader();
    bridge = _Bridge();
    hub = TaskHub(
      bridge: bridge,
      store: TaskStore(directory: support),
      reader: reader,
      journal: _Ledger(),
    );
    await hub.initialize(() => opened++);
    files = [];
    for (final i in [1, 2]) {
      final file = File(p.join(support.path, 'order$i.png'));
      await file.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10, i]);
      files.add(AssistantAttachment(file.path));
    }
  });
  tearDown(() async {
    hub.dispose();
    await support.delete(recursive: true);
  });
  Future<AssistantTask> start({
    AssistantTask? task,
    ValueChanged<AssistantTask>? onReady,
  }) => hub.submit(
    branch: '31d379ee-8efc-4480-89b7-199976c20d11',
    turn: 1,
    request: '只查重',
    files: files,
    resume: task,
    onReady: onReady ?? (_) {},
  );
  test('待关联列表为空时也响应手动解绑，首次读取前和释放后不读账本', () async {
    final journal = _Ledger();
    final other = TaskHub(journal: journal);
    LedgerCoordinator.didChange();
    expect(journal.reads, 0);
    await other.refreshLinks();
    expect(other.links, isEmpty);
    LedgerCoordinator.didChange();
    expect(journal.reads, 2);
    other.dispose();
    LedgerCoordinator.didChange();
    expect(journal.reads, 2);
  });

  test('回到同一批次只订阅原任务，进度单调，拒绝旧通知，部分处理保留待办', () async {
    expect(hub.enabled, isTrue);
    final first = start();
    await reader.entered.future;
    final task = hub.pending.single;
    final joined = start(task: task);
    bridge.act(task.id, task.generation + 1, 'stop');
    reader.release.complete();
    final result = await first;
    expect((await joined).id, result.id);
    expect(reader.reads, 2);
    expect(result.phase, 'waiting');
    expect(bridge.sent.map((e) => e.$3), [1, 2, 3, 4]);
    expect(bridge.sent.map((e) => e.$5), [0, 1, 2, 2]);
    expect(bridge.sent.first.$6, isTrue);
    expect(bridge.sent.last.$6, isFalse);
    expect(bridge.sent.last.$4, 'completed');
    bridge.act(result.id, result.generation, 'open');
    expect(hub.openedId, result.id);
    expect(opened, 1);
    await hub.finish(result, {result.files.last.path});
    final rest = hub.pending.single;
    expect(rest.id, isNot(result.id));
    expect(rest.files, hasLength(1));
    expect(rest.drafts.single.path, rest.files.single.path);
    await hub.remove(rest);
    expect(hub.pending, isEmpty);
  });
  test('仅首次对话请求权限，旧版关闭开关不影响本轮和多附件实时进度', () async {
    SharedPreferences.setMockInitialValues({
      'assistant.notify': false,
      'assistant.monitor': false,
    });
    bridge.permitted = false;
    bridge.allowOnRequest = true;
    await hub.refreshNotificationPermission();
    expect(bridge.permissionRequests, 0);
    final id = await hub.startChat(() {});
    expect(bridge.permissionRequests, 1);
    expect(bridge.sent.single.$4, 'chat');
    await hub.attachmentProgress(id, 0, 2);
    expect(bridge.sent.last.$6, isTrue);
    await hub.endChat(id, stopped: false, failed: false);

    // External revocation must not trigger a new prompt.
    bridge.permitted = false;
    await hub.refreshNotificationPermission();
    final second = await hub.startChat(() {});
    expect(bridge.sent, hasLength(2));
    expect(bridge.permissionRequests, 1);
    await hub.endChat(second, stopped: false, failed: false);
  });

  test('拒绝后跨重启不再请求，系统重新授权后自动恢复进度', () async {
    bridge.permitted = false;
    await hub.refreshNotificationPermission();
    final first = await hub.startChat(() {});
    await hub.attachmentProgress(first, 0, 2);
    expect(bridge.sent, isEmpty);
    expect(bridge.permissionRequests, 1);
    await hub.endChat(first, stopped: false, failed: false);
    hub.dispose();
    hub = TaskHub(
      bridge: bridge,
      store: TaskStore(directory: support),
      journal: _Ledger(),
    );
    await hub.initialize(() {});
    final second = await hub.startChat(() {});
    expect(bridge.sent, isEmpty);
    await hub.endChat(second, stopped: false, failed: false);
    bridge.permitted = true;
    await hub.refreshNotificationPermission();
    final third = await hub.startChat(() {});
    await hub.attachmentProgress(third, 0, 2);
    expect(bridge.sent.map((e) => e.$6), [false, true]);
    expect(bridge.permissionRequests, 1);
    await hub.endChat(third, stopped: false, failed: false);
  });

  test('首次发送已获授权，后来系统关闭通知也不会弹窗', () async {
    final id = await hub.startChat(() {});
    await hub.attachmentProgress(id, 0, 1);
    expect(bridge.sent.map((e) => e.$6), [false, false]);
    await hub.endChat(id, stopped: false, failed: false);
    bridge.permitted = false;
    await hub.refreshNotificationPermission();
    final second = await hub.startChat(() {});
    await hub.endChat(second, stopped: false, failed: false);
    expect(bridge.sent, hasLength(2));
    expect(bridge.permissionRequests, 0);
  });

  test('未授权通知也可停止和恢复，本机任务不重发云端请求', () async {
    bridge.permitted = false;
    await hub.refreshNotificationPermission();
    final work = start();
    await reader.entered.future;
    hub.stop(hub.pending.single.id);
    reader.release.complete();
    final stopped = await work;
    expect(stopped.phase, 'stopped');
    expect(stopped.drafts, isEmpty);
    final done = await start(task: stopped);
    expect(done.phase, 'waiting');
    expect(done.generation, greaterThan(stopped.generation));
    expect(bridge.sent, isEmpty);
    expect(done.drafts, hasLength(2));
  });
  test('聊天仅在读取一批附件期间请求实时进度，结束后忽略迟到事件', () async {
    final id = await hub.startChat(() {});
    for (var i = 0; i <= 2; i++) {
      await hub.attachmentProgress(id, i, 2);
    }
    await hub.endChat(id, stopped: false, failed: false);
    await hub.attachmentProgress(id, 0, 2);
    expect(bridge.sent.map((e) => e.$3), [1, 2, 3, 4]);
    expect(bridge.sent.map((e) => e.$4), [
      'chat',
      'reading',
      'reading',
      'chat',
    ]);
    expect(bridge.sent.map((e) => e.$6), [false, true, true, false]);
    expect(bridge.dismissed, [id]);
  });

  test('普通聊天不提升，终止动作只作用于原请求', () async {
    int stops = 0;
    final id = await hub.startChat(() => stops++);
    expect(bridge.sent.single.$6, isFalse);
    bridge.act(id, 1, 'stop');
    await hub.endChat(id, stopped: true, failed: false);
    bridge.act(id, 1, 'stop');
    expect(stops, 1);
    expect(bridge.dismissed, [id]);
  });

  test('工具与回复通知去重，附件阶段后序号继续递增，过期任务无法更新', () async {
    final id = await hub.startChat(() {});
    await hub.attachmentProgress(id, 0, 2);
    await hub.attachmentProgress(id, 2, 2);
    await hub.chatPhase(id, checking: true);
    await hub.chatPhase(id, checking: true);
    await hub.chatPhase(id, checking: false);
    await hub.endChat(id, stopped: false, failed: false);
    await hub.chatPhase(id, checking: true);
    expect(bridge.sent.map((e) => e.$3), [1, 2, 3, 4, 5]);
    expect(bridge.sent.map((e) => e.$4), [
      'chat',
      'reading',
      'chat',
      'checking',
      'chat',
    ]);
    expect(bridge.sent.map((e) => e.$6), [false, true, false, false, false]);
    expect(bridge.dismissed, [id]);
  });
}
