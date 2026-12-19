import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/rewind.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';

import 'assistant_refresh.dart';
import 'learning_screen.dart';

enum _Mode { both, ledger, chat }

class RewindScreen extends StatefulWidget {
  const RewindScreen({
    super.key,
    required this.session,
    required this.journal,
    required this.onRestore,
    required this.hasDraft,
    this.onNotifications,
    this.initialKeep,
    this.conversation = false,
    this.batch,
  });

  final AssistantSession session;
  final AssistantJournal journal;
  final void Function(String, List<AssistantAttachment>) onRestore;
  final bool hasDraft;
  final VoidCallback? onNotifications;
  final int? initialKeep;
  final bool conversation;
  final String? batch;

  @override
  State<RewindScreen> createState() => _RewindScreenState();
}

class _RewindScreenState extends State<RewindScreen> {
  final _generation = LedgerCoordinator.generation;
  List<JournalEntry>? _history;
  late bool _chat = widget.conversation || widget.initialKeep != null;
  bool _loading = false;
  bool _saving = false;
  bool _redo = false;
  String? _error;
  RewindPoint? _point;
  List<JournalEntry>? _selection;
  _Mode _mode = _Mode.both;

  bool get _preview => _point != null || _selection != null;
  bool get _direct => widget.initialKeep != null;
  bool get _nested => _preview && !_direct;
  bool get _expired =>
      _generation != LedgerCoordinator.generation ||
      (_direct && _point == null) ||
      (_point != null && !_point!.validFor(widget.session));

  @override
  void initState() {
    super.initState();
    final keep = widget.initialKeep;
    if (keep != null && keep >= 0 && keep < widget.session.turns.length) {
      _point = RewindPoint(widget.session, keep);
    }
    if (!_chat || _point?.batches.isNotEmpty == true) _load();
  }

  Future<void> _load() async {
    if (_loading || _saving) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final history = await widget.journal.history();
      if (mounted) _history = history;
    } catch (_) {
      _error = '无法读取操作历史，请稍后重试。';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _back() {
    if (_saving) return;
    if (!_nested) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _point = null;
      _selection = null;
      _error = null;
      _mode = _Mode.both;
      _redo = false;
    });
    if (!_chat) _load();
  }

  void _chooseTurn(int keep) {
    setState(() {
      _error = null;
      _point = RewindPoint(widget.session, keep);
    });
    if (_point!.batches.isNotEmpty) _load();
  }

  void _chooseOperations(List<JournalEntry> items, bool redo) {
    setState(() {
      _error = null;
      _selection = items;
      _mode = _Mode.ledger;
      _redo = redo;
    });
  }

  Future<void> _confirm(List<JournalEntry> entries) async {
    if (_saving || _loading || _error != null || _expired) return;
    final point = _point;
    if (point != null && !point.validFor(widget.session)) return;
    final branch = widget.session.branch;
    final restore = point != null && _mode != _Mode.ledger;
    setState(() => _saving = true);

    if (entries.isNotEmpty) {
      try {
        await widget.journal.change(entries, redo: _redo);
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _error = error is JournalConflict
              ? error.message
              : '未能完成操作，请返回历史重新核对。';
          _saving = false;
        });
        return;
      }
    }

    // A refresh failure after commit must not invite a second submission.
    if (!mounted) return;
    final notes = <String>[];
    var history = _history ?? const <JournalEntry>[];
    if (entries.isNotEmpty) {
      notes.add(
        _redo ? '已重做 ${entries.length} 项。' : '已撤销 ${entries.length} 项。',
      );
      try {
        history = await widget.journal.history();
      } catch (_) {
        history = const [];
        notes.add('请重新打开历史核对状态。');
      }
      if (!mounted) return;
      try {
        await refreshLedger(context);
      } catch (_) {
        notes.add('请重新打开账本查看。');
      }
    }
    if (!mounted) return;
    final files = restore
        ? await point.recover(history)
        : const <AssistantAttachment>[];
    if (!mounted) return;
    final changed =
        (point == null || point.validFor(widget.session)) &&
        widget.session.rewind(
          branch: branch,
          keep: restore ? point.keep : null,
          statuses: receiptStatuses(history),
        );
    if (restore && changed) {
      widget.onRestore(point.text, files);
      notes.add('已回到发送前，草稿未发送。');
      final missed = point.target.files.length - files.length;
      if (missed > 0) notes.add('$missed 份附件不可用或重复。');
    } else if (!changed) {
      notes.add('对话已切换，未更改当前对话。');
    }
    Navigator.of(context).pop(notes.join());
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving && !_nested,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _nested) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(_preview ? (_redo ? '预览重做' : '预览回退') : '操作历史'),
          actions: [
            if (!_preview)
              HyperIconAction(
                tooltip: '自动保存与关联',
                icon: const HyperIcon(Icons.tune_rounded),
                onPressed: () => openLearning(context),
              ),
            if (!_preview && widget.onNotifications != null)
              HyperIconAction(
                tooltip: '进度通知设置',
                icon: const HyperIcon(Icons.notifications_outlined),
                onPressed: widget.onNotifications,
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListenableBuilder(
                listenable: widget.session,
                builder: (_, _) => _expired && !_saving
                    ? const Center(child: Text('账本或对话已切换，请返回后重新选择。'))
                    : ListView(
                        key: ValueKey((_chat, _preview)),
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        children: [
                          if (!_preview && widget.batch == null)
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final chat in [false, true])
                                  ChoiceChip(
                                    label: Text(chat ? '对话回退' : '账本操作'),
                                    selected: _chat == chat,
                                    onSelected: _loading
                                        ? null
                                        : (selected) {
                                            if (!selected) return;
                                            setState(() {
                                              _chat = chat;
                                              _error = null;
                                            });
                                            if (!chat) _load();
                                          },
                                  ),
                              ],
                            ),
                          if (_loading)
                            const HyperProgress.line()
                          else if (_preview)
                            ..._confirmation()
                          else if (_chat)
                            ..._conversation()
                          else if (_error != null) ...[
                            Text(_error!),
                            HyperAction(
                              tone: HyperTone.text,
                              onPressed: _load,
                              child: const Text('重试'),
                            ),
                          ] else
                            ..._operations(),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Iterable<Widget> _conversation() sync* {
    final turns = widget.session.turns;
    yield _heading('选择回退位置');
    yield const Text('仅显示当前对话。回退后可修改草稿再发送。');
    if (turns.isEmpty) yield const Text('还没有可回退的消息。');
    for (final (i, turn) in turns.indexed.toList().reversed) {
      yield AppCard(
        padding: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '第 ${turn.sequence} 轮',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(turn.question, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 6),
              Text(
                turn.visibleAnswer,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Wrap(
                children: [
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => _chooseTurn(i),
                    child: const Text('回到发送前'),
                  ),
                  if (i + 1 < turns.length)
                    HyperAction(
                      tone: HyperTone.text,
                      onPressed: () => _chooseTurn(i + 1),
                      child: const Text('保留到这里'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
  }

  Iterable<Widget> _operations() sync* {
    yield _heading(widget.batch == null ? '本机助手记录' : '本批操作');
    yield const Text('保留 30 天。撤销或重做只影响选中的账本操作，不会重发请求。');
    final groups = journalBatches(_history ?? const []);
    if (widget.batch != null) {
      groups.removeWhere((key, _) => key != widget.batch);
    }
    if (groups.isEmpty) {
      yield Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text(widget.batch == null ? '暂无可回退的操作。' : '这批记录已不可用。'),
      );
    }
    for (final group in groups.values) {
      final first = group.first;
      final active = group.where((e) => e.active).toList();
      final inactive = group.where((e) => !e.active).toList();
      final day = DateFormatter.formatStorage(first.time);
      final clock = TimeOfDay.fromDateTime(first.time).format(context);
      yield AppCard(
        padding: EdgeInsets.zero,
        child: HyperDisclosure(
          key: ValueKey(first.batch),
          initiallyExpanded: widget.batch != null,
          title: Text('$day  $clock'),
          detail: Text(
            '第 ${first.turn} 轮 · 生效 ${active.length} 项 · 已撤销 ${inactive.length} 项',
          ),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          children: [
            Wrap(
              children: [
                if (active.isNotEmpty)
                  HyperAction(
                    tone: HyperTone.text,
                    icon: const HyperIcon(Icons.undo_rounded),
                    child: const Text('撤销本批'),
                    onPressed: () => _chooseOperations(active, false),
                  ),
                if (inactive.isNotEmpty)
                  HyperAction(
                    tone: HyperTone.text,
                    icon: const HyperIcon(Icons.redo_rounded),
                    child: const Text('重做本批'),
                    onPressed: () => _chooseOperations(inactive, true),
                  ),
              ],
            ),
            for (final entry in group) ...[
              const Divider(),
              Text(entry.label),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => _chooseOperations([entry], !entry.active),
                  child: Text(entry.active ? '撤销这一步' : '重做这一步'),
                ),
              ),
            ],
          ],
        ),
      );
    }
  }

  Iterable<Widget> _confirmation() sync* {
    final history = _history ?? const <JournalEntry>[];
    final point = _point;
    final items = point?.active(history) ?? _selection!;
    final missing =
        point != null &&
        point.batches
            .difference(history.map((e) => e.batch).toSet())
            .isNotEmpty;
    final available = point == null || point.validFor(widget.session);
    final restore = point != null && _mode != _Mode.ledger;
    final entries = _mode == _Mode.chat ? <JournalEntry>[] : items;
    final enabled =
        available &&
        _error == null &&
        (!missing || _mode == _Mode.chat) &&
        (restore || entries.isNotEmpty) &&
        !_saving;

    if (point != null) {
      yield _heading('回到第 ${point.target.sequence} 轮发送前');
      yield Text(
        point.target.question,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      );
      if (items.isNotEmpty || missing) {
        yield Wrap(
          spacing: 8,
          children: [
            for (final mode in _Mode.values)
              ChoiceChip(
                label: Text(switch (mode) {
                  _Mode.both => '一起回退',
                  _Mode.chat => '仅对话',
                  _Mode.ledger => '仅账本',
                }),
                selected: _mode == mode,
                onSelected: _saving
                    ? null
                    : (selected) {
                        if (selected) setState(() => _mode = mode);
                      },
              ),
          ],
        );
      }
    }

    yield _heading('会改变');
    if (restore) {
      yield Text(
        '移除当前分支最后 ${point.count} 轮，恢复这轮文字与 ${point.target.files.length} 份附件中仍可用的原件。',
      );
      if (widget.hasDraft) yield const Text('现有输入和附件列表会被替换。');
    }
    if (entries.isNotEmpty) {
      final files = entries.where((e) => e.kind != 'link').length;
      final links = entries.length - files;
      yield Text(
        '${_redo ? '重做' : '撤销'} ${entries.length} 项 · 单据和受管文件 $files 份 · 关联 $links 条',
      );
      for (final entry in entries) {
        yield Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(entry.label),
        );
      }
    }
    yield _heading('会保留');
    if (!restore) yield const Text('当前对话和未发送的草稿会保留。');
    if (entries.isEmpty) {
      yield Text(
        items.isEmpty
            ? '账本保持原样。'
            : '已保存的 ${items.length} 项操作及其关联证据不变。再次提交会先查重。',
      );
    }
    yield const Text('手工操作、其他会话的写入、相册原件及已导出文件都不受影响。');
    yield _heading('需处理');
    if (entries.isNotEmpty) {
      yield const Text('若记录有后续修改、其他关联或缺失文件，整次操作会中止。导出材料如有变化请重新生成。');
      if (entries.any((e) => e.kind == 'link')) {
        yield const Text('关联变化可能影响同票其他订单的分摊。');
      }
    }
    if (restore) yield const Text('对话只在本机内存中保留。已发出的内容和模型费用无法撤回。');
    if (missing) yield const Text('部分操作历史已不可用，无法同步恢复账本。仅回退对话会保留全部账目。');
    if (!available) yield const Text('对话已切换，请返回重新选择。');
    if (_error != null) {
      yield Text(
        _error!,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    yield const SizedBox(height: 20);
    if (_saving) {
      yield const HyperProgress.line();
    } else {
      yield HyperAction(
        onPressed: enabled ? () => _confirm(entries) : null,
        child: Text(
          _redo
              ? '确认重做'
              : restore
              ? '确认回退'
              : '确认撤销',
        ),
      );
    }
    yield HyperAction(
      tone: HyperTone.text,
      onPressed: _saving ? null : _back,
      child: const Text('取消'),
    );
  }
}
