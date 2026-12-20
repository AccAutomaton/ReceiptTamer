import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';

void main() {
  late Directory root, home;
  late TaskStore store;
  late List<AssistantAttachment> files;
  const ledger = 'current-ledger';
  final rejected = throwsA(isA<TaskStoreException>());

  setUp(() async {
    root = await Directory.systemTemp.createTemp('receipt_tamer_tasks_');
    home = Directory(p.join(root.path, 'assistant_tasks'));
    store = TaskStore(directory: root);
    files = [];
    for (final folder in ['first', 'second']) {
      final file = File(p.join(root.path, folder, '外卖订单.png'));
      await file.parent.create();
      await file.writeAsString(folder);
      files.add(AssistantAttachment(file.path));
    }
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<AssistantTask> prepare({String identity = ledger}) => store.prepare(
    ledger: identity,
    branch: 'original-branch',
    turn: 3,
    request: '只查重',
    files: files,
  );
  File manifest(AssistantTask task) =>
      File(p.join(home.path, task.id, 'manifest.json'));
  Future<List<IntakeDraft>> drafts(AssistantTask task) async => [
    for (final file in task.files)
      IntakeDraft(
        path: file.path,
        isInvoice: false,
        checked: true,
        name: '商家',
        amountCents: 1215,
        hash: await intakeDigest(file.path),
        evidence: '实付金额 12.15',
      ),
  ];

  test('回退后重新处理保留原文件名，摘要变化的恢复副本不能送进新任务', () async {
    final task = await prepare();
    final original = task.recordedFiles(files).first;
    final recovery = await File(
      p.join(root.path, 'rt_held.png'),
    ).writeAsString('first');
    files = [
      original.recorded(original.expectedHash!, copyPath: recovery.path),
    ];
    final repeated = await prepare();
    expect(repeated.files.single.name, '外卖订单.png');
    expect(repeated.sha256At(0), task.sha256At(0));
    await recovery.writeAsString('replaced');
    await expectLater(prepare(), rejected);
    expect(await store.pending(ledger), hasLength(2));
  });

  test('同名文件使用独立副本，冷启动核对会保留草稿但不继承路径和授权', () async {
    final task = await prepare();
    expect(task.generation, 1);
    expect(task.phase, 'preparing');
    expect(task.files.first.name, task.files.last.name);
    expect(task.files.first.path, isNot(task.files.last.path));
    await File(files.first.path).delete();
    expect(await File(task.files.first.path).readAsString(), 'first');
    expect(await File(task.files.last.path).readAsString(), 'second');
    final ready = await store.update(
      task,
      phase: 'waiting',
      done: 2,
      drafts: await drafts(task),
    );
    expect(ready.drafts.first.checked, isTrue);
    final text = await manifest(ready).readAsString();
    expect(text, isNot(contains('"path"')));
    expect(text, isNot(contains('"checked"')));
    expect(text, isNot(contains('"duplicates"')));
    final json = jsonDecode(text);
    json['drafts'][0].addAll({
      'path': files.last.path,
      'checked': true,
      'approved': true,
      'duplicates': [
        {'ledgerId': 88},
      ],
    });
    await manifest(ready).writeAsString(jsonEncode(json));
    final recovered = (await TaskStore(directory: root).pending(ledger)).single;
    expect(recovered.phase, 'waiting');
    expect(recovered.request, '只查重');
    expect(recovered.turn, 3);
    expect(recovered.drafts.first.evidence, '实付金额 12.15');
    expect(recovered.drafts.first.checked, isFalse);
    expect(recovered.drafts.first.duplicates, isEmpty);
    expect(recovered.drafts.first.path, task.files.first.path);
    final edited = await store.update(
      recovered,
      phase: 'waiting',
      done: 1,
      drafts: [recovered.drafts.first.copyWith(name: '手工修改')],
    );
    expect(edited.drafts.single.name, '手工修改');
    expect(edited.generation, 1);
  });

  test('活跃任务不被误停，中断后只能显式重试，旧代次不能更新、移除或保留剩余项', () async {
    final task = await prepare();
    final reading = await store.update(task, phase: 'reading', done: 1);
    expect(
      (await store.pending(ledger, running: {reading.id})).single.phase,
      'reading',
    );
    final restored = (await store.pending(ledger)).single;
    expect(restored.phase, 'stopped');
    expect(restored.done, 1);
    await expectLater(
      store.update(reading, phase: 'checking', done: 2),
      rejected,
    );
    final fresh = await store.resume(restored);
    expect(fresh.id, task.id);
    expect(fresh.generation, 2);
    await expectLater(store.resume(restored), rejected);
    await expectLater(
      store.update(restored, phase: 'waiting', done: 2),
      rejected,
    );
    await expectLater(store.remove(restored), rejected);
    await expectLater(store.retain(restored, {}), rejected);
    final restarted = await store.update(fresh, phase: 'reading', done: 0);
    expect(restarted.done, 0);
    final stopped = await store.update(restarted, phase: 'stopped', done: 0);
    await expectLater(
      store.update(restarted, phase: 'waiting', done: 1),
      rejected,
    );
    final retried = await store.resume(stopped);
    await store.update(retried, phase: 'failed', done: 1);
    expect((await store.pending(ledger)).single.phase, 'failed');
  });

  test('不同实例并发恢复时只有一次生效，已完成任务不再出现', () async {
    final task = await prepare();
    final a = store.resume(task);
    final b = TaskStore(directory: root).resume(task);
    await expectLater(b, rejected);
    final live = await a;
    await store.update(live, phase: 'completed', done: 2);
    expect(await store.pending(ledger), isEmpty);
    expect(await manifest(task).exists(), isFalse);
  });

  test('仅保存发票后，只有确认全为订单的剩余副本可以独立核对，预览限制保留', () async {
    for (final request in ['只保存发票', '先看看，只保存发票', '只查重']) {
      final task = await store.prepare(
        ledger: ledger,
        branch: 'first',
        turn: 1,
        request: request,
        files: files,
      );
      final rows = await drafts(task);
      final ready = await store.update(
        task,
        phase: 'waiting',
        done: 2,
        drafts: [rows.first.copyWith(isInvoice: true), rows.last],
      );
      expect(ready.reviewRequest, request);
      await store.retain(ready, {ready.files.last.path});
      final pending = (await store.pending(ledger)).single;
      expect(pending.request, request);
      expect(pending.reviewRequest, request == '只保存发票' ? '核对剩余订单' : request);
      expect(
        (await store.resume(pending)).reviewRequest,
        pending.reviewRequest,
      );
      await store.clear();
    }
  });

  test('保留部分草稿先核验剩余副本，已手工转走的文件不必存在', () async {
    final task = await prepare();
    final ready = await store.update(
      task,
      phase: 'waiting',
      done: 2,
      drafts: await drafts(task),
    );
    final remaining = ready.files.last;
    await File(ready.files.first.path).delete();
    await expectLater(store.retain(ready, {files.first.path}), rejected);
    await File(remaining.path).writeAsString('modified');
    await expectLater(store.retain(ready, {remaining.path}), rejected);
    expect(await manifest(task).exists(), isTrue);
    await File(remaining.path).writeAsString('second');
    final next = (await store.retain(ready, {remaining.path}))!;
    expect(next.id, isNot(ready.id));
    expect(next.phase, 'waiting');
    expect(next.generation, 1);
    expect(next.done, 1);
    expect(next.drafts.single.amountCents, 1215);
    expect(next.drafts.single.path, next.files.single.path);
    expect(next.drafts.single.checked, isFalse);
    expect(await File(next.files.single.path).readAsString(), 'second');
    expect(await manifest(task).exists(), isFalse);
    expect(await store.retain(next, {}), isNull);
    expect(await store.pending(ledger), isEmpty);
    expect(await File(files.first.path).exists(), isTrue);
  });

  test('清退旧清单前中断，重入只保留已完整发布的新任务', () async {
    final task = await prepare();
    final original = await manifest(task).readAsBytes();
    final next = (await store.retain(task, {task.files.last.path}))!;
    expect(next.sha256At(0), task.sha256At(1));
    // Reconstruct the instant after the new manifest became visible.
    for (final (i, file) in task.files.indexed) {
      await File(file.path).parent.create(recursive: true);
      await File(files[i].path).copy(file.path);
    }
    await manifest(task).writeAsBytes(original);
    final pending = await TaskStore(directory: root).pending(ledger);
    expect(pending.single.id, next.id);
    expect(await manifest(task).exists(), isFalse);
    expect(await manifest(next).exists(), isTrue);
  });

  test('丢失、篡改、损坏清单和路径穿越只影响各自任务', () async {
    final missing = await prepare(),
        changed = await prepare(),
        broken = await prepare(),
        escaped = await prepare(),
        other = await prepare();
    await File(missing.files.first.path).delete();
    await File(changed.files.last.path).writeAsString('tampered');
    await manifest(broken).writeAsString('{');
    final map = jsonDecode(await manifest(escaped).readAsString());
    map['files'][0]['name'] = '../outside.png';
    await manifest(escaped).writeAsString(jsonEncode(map));
    for (final task in [missing, changed, broken, escaped]) {
      await expectLater(store.resume(task), rejected);
    }
    expect((await store.pending(ledger)).single.id, other.id);
  });

  test('准备中途失败不发布半成品，写入失败不覆盖旧进度，输入和其他目录保留', () async {
    final file = File(files.last.path);
    await file.writeAsBytes([]);
    await expectLater(prepare(), rejected);
    expect(await home.list().toList(), isEmpty);
    await file.writeAsString('second');
    final task = await prepare();
    final prior = await manifest(task).readAsString();
    await Directory(
      p.join(manifest(task).parent.path, '.manifest.tmp'),
    ).create();
    await expectLater(store.update(task, phase: 'reading', done: 1), rejected);
    expect(await manifest(task).readAsString(), prior);
    await expectLater(store.update(task, phase: 'reading', done: 3), rejected);
    await expectLater(
      store.update(
        task,
        phase: 'reading',
        done: 0,
        drafts: [IntakeDraft(path: file.path, isInvoice: false)],
      ),
      rejected,
    );
    final other = await Directory(p.join(home.path, 'unrelated')).create();
    await store.clear();
    expect(await manifest(task).exists(), isFalse);
    expect(await file.readAsString(), 'second');
    expect(await other.exists(), isTrue);
  });

  test('还原后旧代次立即失效，新账本只回收旧任务目录', () async {
    final old = await prepare(identity: 'previous-ledger');
    LedgerCoordinator.didRestore();
    await expectLater(store.resume(old), rejected);
    await expectLater(store.remove(old), rejected);
    final current = await prepare();
    expect((await store.pending(ledger)).single.id, current.id);
    expect(await manifest(old).exists(), isFalse);
    expect(await File(files.first.path).exists(), isTrue);
  });
}
