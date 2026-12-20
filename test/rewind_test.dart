import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/rewind.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/screens/assistant/assistant_screen.dart';
import 'package:receipt_tamer/presentation/screens/assistant/rewind_screen.dart';

class _Offline extends DeepSeekAdapter {
  final reply = Completer<String>();
  Future<void>? cancellation;
  @override
  Future<String> chat({
    required String connectionId,
    required List<Map<String, String>> messages,
    required bool consented,
    Future<void>? cancelSignal,
  }) {
    cancellation = cancelSignal;
    return reply.future;
  }

  String? connection;
  @override
  Future<DeepSeekAccount> account() async =>
      DeepSeekAccount(connectionId: connection);
}

class _Entry extends Fake implements JournalEntry {
  _Entry(
    this.batch,
    this.seq, {
    this.active = true,
    this.path,
    this.hash,
    this.manuallyChanged = false,
  });
  @override
  final String batch;
  @override
  final int seq;
  @override
  final bool active;
  @override
  final String? path;
  @override
  final String? hash;
  @override
  String get label => '订单 #$seq';
  @override
  DateTime get time => DateTime(2026, 12, 12);
  @override
  int get turn => 1;
  @override
  String get kind => 'order';
  @override
  final bool manuallyChanged;
  @override
  Iterable<String> get references => ['o$seq'];
}

class _Link extends _Entry {
  _Link(super.batch, super.seq, {super.active});
  @override
  String get kind => 'link';
  @override
  List<String> get linkLabels => ['发票 #20', '关联订单 #$seq'];
  @override
  String get label => linkLabels.join(' ');
  @override
  Iterable<String> get references => ['i20', 'o$seq'];
}

class _Journal extends AssistantJournal {
  List<_Entry> rows = [
    _Entry('other', 4),
    _Entry('old', 3, active: false),
    _Entry('old', 2),
    _Entry('old', 1),
  ];
  final calls = <(bool, List<int>)>[];
  bool conflict = false;
  Completer<void>? pending;
  @override
  Future<List<JournalEntry>> history() async => [...rows];
  @override
  Future<void> change(List<JournalEntry> entries, {required bool redo}) async {
    calls.add((redo, entries.map((e) => e.seq).toList()));
    await pending?.future;
    if (conflict) throw const JournalConflict('该记录已被手工修改');
    rows = [
      for (final e in rows)
        entries.contains(e) ? _Entry(e.batch, e.seq, active: redo) : e,
    ];
  }
}

void main() {
  late _Offline adapter;
  late AssistantSession session;
  late _Journal journal;
  String? restored;
  setUp(() {
    adapter = _Offline();
    session = AssistantSession(adapter);
    journal = _Journal();
    restored = null;
  });
  tearDown(() {
    session.dispose();
    adapter.dispose();
  });

  bool record(String id, {List<AssistantAttachment> files = const []}) =>
      session.committed(
        branch: session.branch,
        turn: session.reserveTurn(),
        batch: id,
        request: '整理 $id',
        files: files,
      );

  test('同一分支的后台回执按发送顺序归位，回退只涉及选中的轮次', () {
    final first = session.reserveTurn();
    expect(record('later'), isTrue);
    bool finish() => session.committed(
      branch: session.branch,
      turn: first,
      batch: 'first',
      request: '',
      files: const [],
    );
    expect(finish(), isTrue);
    expect(finish(), isFalse);
    expect(session.turns.map((t) => t.batch), ['first', 'later']);
    expect(RewindPoint(session, 1).batches, {'later'});
  });

  test('回退后保留祖先批次，跳过仅回退对话留下的分支和已撤销记录，迟到回执作废', () async {
    expect(record('old'), isTrue);
    expect(record('other'), isTrue);
    final branch = session.branch;
    final sequence = session.reserveTurn();
    final oldPoint = RewindPoint(session, 1);
    expect(session.rewind(branch: branch, keep: 1), isTrue);
    expect(session.branch, isNot(branch));
    expect(oldPoint.validFor(session), isFalse);
    expect(
      session.committed(
        branch: branch,
        turn: sequence,
        batch: 'late',
        request: '',
        files: const [],
      ),
      isFalse,
    );
    expect(record('new'), isTrue);
    final point = RewindPoint(session, 0);
    expect(point.batches, {'old', 'new'});
    expect(point.active(await journal.history()).map((e) => e.seq), [2, 1]);
    expect(session.turns.last.sequence, greaterThan(sequence));
    expect(session.contextCount, 0);
  });

  test('缓存路径被复用时按原件摘要从本批回执与保留草稿恢复顺序和同名文件', () async {
    final dir = await Directory.systemTemp.createTemp('rewind-parts-');
    addTearDown(() => dir.delete(recursive: true));
    final old = await File('${dir.path}/bill.png').writeAsString('unrelated');
    final committed = await File(
      '${dir.path}/rt_ledger.png',
    ).writeAsString('saved');
    final pending = await File(
      '${dir.path}/pending.png',
    ).writeAsString('review');
    final firstHash = await intakeDigest(pending.path);
    final secondHash = await intakeDigest(committed.path);
    record(
      'both',
      files: [
        AssistantAttachment(old.path).recorded(firstHash),
        AssistantAttachment('${dir.path}/folder/bill.png').recorded(secondHash),
      ],
    );
    final point = RewindPoint(session, 0);
    final history = [
      _Entry('both', 1, path: committed.path, hash: secondHash),
      _Entry('other', 2, path: pending.path, hash: firstHash),
    ];
    final retained = [AssistantAttachment(pending.path).recorded(firstHash)];
    final found = await point.recover(history, pending: retained);
    expect(found.map((f) => f.name), ['bill.png', 'bill.png']);
    expect(found.map((f) => f.path), [pending.path, committed.path]);
    expect(found.map((f) => f.expectedHash), [firstHash, secondHash]);
    expect((await point.recover(history)).single.path, committed.path);
    await pending.writeAsString('changed');
    await committed.writeAsString('changed');
    expect(await point.recover(history, pending: retained), isEmpty);
  });

  test('原始缓存丢失时从同批次恢复文件，校验摘要并排除其他会话的附件', () async {
    final dir = await Directory.systemTemp.createTemp('rewind-check-');
    addTearDown(() => dir.delete(recursive: true));
    final original = AssistantAttachment('${dir.path}/missing.png');
    final copy = await File('${dir.path}/copy.png').writeAsString('fixture');
    record('old', files: [original]);
    final point = RewindPoint(session, 0);
    final hash = await intakeDigest(copy.path);
    final rows = [_Entry('old', 1, path: copy.path, hash: hash, active: false)];
    expect((await point.recover(rows)).single.path, copy.path);
    expect(
      await point.recover([_Entry('other', 1, path: copy.path, hash: hash)]),
      isEmpty,
    );
    await copy.writeAsString('changed');
    expect(await point.recover(rows), isEmpty);
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final finder = find.text(label).first;
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> preview(
    WidgetTester tester, {
    bool receipt = false,
    double scale = 1,
  }) async {
    record('old');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) => RewindScreen(
                    session: session,
                    journal: journal,
                    hasDraft: false,
                    onRestore: (text, files) => restored = text,
                    initialKeep: receipt ? null : 0,
                    batch: receipt ? 'old' : null,
                  ),
                ),
              ),
              child: const Text('打开历史'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, '打开历史');
    expect(journal.calls, isEmpty);
  }

  testWidgets('回退必须确认，重复点击最多提交一次，冲突保留聊天和草稿', (tester) async {
    await preview(tester);
    expect(find.text('订单 #2'), findsOneWidget);
    expect(find.text('订单 #3'), findsNothing);
    expect(find.text('订单 #4'), findsNothing);
    journal.conflict = true;
    final pending = journal.pending = Completer<void>();
    final confirm = find.text('确认回退');
    await tester.scrollUntilVisible(confirm, 240);
    await tester.pumpAndSettle();
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(confirm);
    await tester.tap(confirm);
    await tester.pump();
    expect(journal.calls, hasLength(1));
    expect(journal.calls.single.$2, [2, 1]);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('该记录已被手工修改'), findsOneWidget);
    expect(session.turns.single.batch, 'old');
    expect(restored, isNull);
  });

  testWidgets('账本冲突后切换仅对话可恢复草稿，不再写入账本', (tester) async {
    journal.conflict = true;
    await preview(tester);
    await tester.scrollUntilVisible(find.text('确认回退'), 240);
    await tap(tester, '确认回退');
    expect(find.text('该记录已被手工修改'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('仅对话'), -240);
    await tap(tester, '仅对话');
    expect(find.text('该记录已被手工修改'), findsNothing);
    await tap(tester, '确认回退');
    expect(journal.calls, hasLength(1));
    expect(restored, '整理 old');
  });

  testWidgets('重做冲突可打开占用批次，返回不修改，单独确认后不会自动重做旧关联', (tester) async {
    journal.rows = [_Link('other', 4), _Link('old', 3, active: false)];
    await preview(tester, receipt: true);
    await tap(tester, '重做这一步');
    expect(find.text('无法重做'), findsOneWidget);
    expect(find.text('仍处于撤销状态'), findsOneWidget);
    expect(find.text('确认重做'), findsNothing);
    await tap(tester, '查看本批');
    expect(find.text('关联订单 #4'), findsOneWidget);
    expect(find.semantics.byLabel(RegExp('发票 #20 关联订单 #4')), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('无法重做'), findsOneWidget);
    expect(journal.calls, isEmpty);
    await tap(tester, '查看本批');
    await tap(tester, '撤销这一步');
    expect(journal.calls, isEmpty);
    await tap(tester, '确认撤销');
    expect(journal.calls.single.$1, isFalse);
    expect(journal.calls.single.$2, [4]);
    expect(find.text('打开历史'), findsOneWidget);
  });

  testWidgets('取消回退仍在展开批次，长单据在大字屏可达', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await preview(tester, receipt: true, scale: 2);
    await tap(tester, '重做这一步');
    await tester.scrollUntilVisible(find.text('取消'), 240);
    await tap(tester, '取消');
    expect(find.text('重做这一步'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(journal.calls, isEmpty);
  });

  testWidgets('预检发现手工变更时只显示原回执及一并保留的操作，切到仅对话可继续', (tester) async {
    journal.rows = [_Entry('old', 2, manuallyChanged: true), _Entry('old', 1)];
    session.reserveTurn();
    await preview(tester);
    expect(find.text('回到第 1 轮发送前'), findsOneWidget);
    expect(find.text('无法回退'), findsOneWidget);
    expect(find.text('会改变'), findsNothing);
    expect(find.text('订单 #2'), findsOneWidget);
    expect(find.text('订单 #1'), findsOneWidget);
    expect(find.text('确认回退'), findsNothing);
    await tap(tester, '仅账本');
    expect(find.text('从第 1 轮起撤销账本操作'), findsOneWidget);
    await tap(tester, '仅对话');
    expect(find.text('无法回退'), findsNothing);
    await tap(tester, '确认回退');
    expect(restored, '整理 old');
    expect(journal.calls, isEmpty);
  });

  testWidgets('单步手工变更直接标出原回执，保留限制入口且不重复批量按钮', (tester) async {
    journal.rows = [_Entry('old', 2, manuallyChanged: true)];
    await preview(tester, receipt: true);
    expect(find.text('原回执 · 订单 #2'), findsOneWidget);
    expect(find.text('含手动变更'), findsOneWidget);
    expect(find.text('撤销本批'), findsNothing);
    await tap(tester, '查看限制');
    expect(find.text('无法回退'), findsOneWidget);
    await tap(tester, '返回');
    expect(find.text('查看限制'), findsOneWidget);
    expect(journal.calls, isEmpty);
  });

  testWidgets('仅回退对话明确保留数量，不调用写操作', (tester) async {
    await preview(tester);
    await tap(tester, '仅对话');
    expect(find.textContaining('已保存的 2 项'), findsOneWidget);
    await tap(tester, '确认回退');
    expect(journal.calls, isEmpty);
    expect(session.turns, isEmpty);
    expect(restored, '整理 old');
  });

  testWidgets('窄屏大字仍可预览并确认同步回退，已撤销和无关记录保持原样', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final branch = session.branch;
    await preview(tester, scale: 2);
    await tester.scrollUntilVisible(find.text('确认回退'), 240);
    await tap(tester, '确认回退');
    expect(tester.takeException(), isNull);
    expect(journal.calls.single.$2, [2, 1]);
    expect(session.turns, isEmpty);
    expect(session.branch, isNot(branch));
    expect(restored, '整理 old');
  });

  test('还原账本会停止在途请求，迟到的回复不能进入新会话', () async {
    adapter.connection = 'valid';
    await session.refresh();
    record('old');
    final branch = session.branch;
    final result = session.send(
      approvedConnection: 'valid',
      text: '请检查',
      includeContext: false,
    );
    expect(session.pending, isNotNull);
    LedgerCoordinator.didRestore();
    await adapter.cancellation;
    adapter.reply.complete('迟到的回复');
    expect(await result, isFalse);
    expect(session.pending, isNull);
    expect(session.turns, isEmpty);
    expect(session.branch, isNot(branch));
  });

  testWidgets('还原后草稿与附件清空，过期文件选择结果不能回填', (tester) async {
    final selected = Completer<List<AssistantAttachment>>();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(
          adapter: adapter,
          journal: journal,
          pickFiles: () => selected.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('assistant_input'));
    await tester.enterText(input, '旧草稿');
    await tester.tap(find.byTooltip('添加图片或 PDF'));
    LedgerCoordinator.didRestore();
    selected.complete(const [AssistantAttachment('/old.png')]);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('old.png'), findsNothing);
  });

  testWidgets('仅回退账本保留对话，并按当前状态标记回执', (tester) async {
    await preview(tester);
    await tap(tester, '仅账本');
    await tap(tester, '确认撤销');
    expect(journal.calls.single.$1, isFalse);
    expect(session.turns.single.status, '已撤销');
    expect(restored, isNull);
  });

  testWidgets('回执逐条重做只包含已撤销的步骤', (tester) async {
    await preview(tester, receipt: true);
    await tap(tester, '重做这一步');
    expect(journal.calls, isEmpty);
    await tap(tester, '确认重做');
    expect(journal.calls.single.$1, isTrue);
    expect(journal.calls.single.$2, [3]);
    expect(session.turns.single.status, '已保存');
  });

  testWidgets('离线命令可选择回退点，原消息回到输入框，未自动提交', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AssistantScreen(adapter: adapter, journal: journal),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('assistant_input'));
    Future<void> send(String value) async {
      await tester.enterText(input, value);
      await tester.pump();
      await tester.tap(find.byTooltip('发送文字'));
      await tester.pumpAndSettle();
    }

    await send('打开第二笔');
    expect(find.text('本机查询'), findsOneWidget);
    await tester.longPress(find.text('打开第二笔'));
    await tester.pumpAndSettle();
    await tap(tester, '回到发送前');
    await tap(tester, '取消');
    await send('/rewind');
    await tap(tester, '回到发送前');
    await tap(tester, '确认回退');
    expect(tester.widget<TextField>(input).controller!.text, '打开第二笔');
    expect(find.text('本机查询'), findsNothing);
    expect(journal.calls, isEmpty);
  });
}
