import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';

import '../../../application/assistant/assistant_attachment.dart';
import '../../../application/assistant/intake.dart';
import '../../../application/assistant/intake_request.dart';
import '../../../application/assistant/journal.dart';
import '../../../application/assistant/pair_review.dart';
import '../../../application/assistant/pair_selection.dart';
import '../../../application/assistant/pairing.dart';
import '../../../application/assistant/task_hub.dart';
import '../../../application/assistant/task_store.dart';
import '../../../data/services/ledger_coordinator.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import 'assistant_attachments.dart';
import 'assistant_refresh.dart';
import 'assistant_rules.dart';
import 'intake_preview.dart';
import 'learning_screen.dart';
import 'pair_review_card.dart';

class ReviewDesk extends StatefulWidget {
  const ReviewDesk({
    super.key,
    required this.files,
    required this.request,
    required this.journal,
    required this.hub,
    required this.allowAutoSave,
    required this.onConsumed,
    required this.onPrepared,
    required this.branch,
    required this.turn,
    required this.onCommitted,
    this.resume,
    this.links,
    this.onSaved,
  });
  final List<AssistantAttachment> files;
  final String request;
  final AssistantJournal journal;
  final TaskHub hub;
  final bool allowAutoSave;
  final ValueChanged<String> onConsumed;
  final ValueChanged<JournalPlan> onCommitted;
  final ValueChanged<List<AssistantAttachment>> onPrepared;
  final String branch;
  final int turn;
  final AssistantTask? resume;
  final LinkBatch? links;
  final ValueChanged<AutoReceipt>? onSaved;

  @override
  State<ReviewDesk> createState() => _ReviewDeskState();
}

class _ReviewDeskState extends State<ReviewDesk> {
  final _instance = LedgerCoordinator.generation;

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.restored.addListener(_invalidate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.links != null) {
        setState(() => _processing = false);
        unawaited(_changed(const []));
      } else {
        unawaited(_prepare(widget.resume));
      }
    });
  }

  TaskHub get hub => widget.hub;
  AssistantTask? _task;
  bool _processing = true;
  AutoReceipt? _receipt;
  final _selection = PairSelection();
  int _refresh = 0;
  Set<int> get _preselected => _selection.preselected;
  bool get linking => widget.links != null;
  String? _interruption;
  Future<void> _prepare(AssistantTask? previous) async {
    if (_instance != LedgerCoordinator.generation) return;
    setState(() {
      _processing = true;
      _interruption = null;
    });
    try {
      final originals = widget.files;
      final consume = widget.onConsumed;
      final prepared = widget.onPrepared;
      final saved = widget.onSaved;
      final owner = ProviderScope.containerOf(context, listen: false);
      final routeContext = context;
      final result = await hub.submit(
        files: widget.files,
        branch: widget.branch,
        turn: widget.turn,
        request: widget.request,
        allowAutoSave: widget.allowAutoSave,
        resume: previous,
        onSaved: (receipt) {
          if (_instance != LedgerCoordinator.generation) return;
          _receipt = receipt;
          unawaited(refreshLedger(routeContext, owner: owner));
          saved?.call(receipt);
        },
        onReady: (task) {
          prepared(task.recordedFiles(originals));
          if (previous == null) {
            for (final file in originals) {
              consume(file.path);
            }
          }
          if (mounted) setState(() => _task = task);
        },
      );
      if (!mounted || _instance != LedgerCoordinator.generation) return;
      if (_receipt != null || result.phase == 'completed') {
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
        return;
      }
      setState(() {
        _task = result;
        files
          ..clear()
          ..addAll(result.files);
        drafts = result.drafts;
        if (result.phase != 'waiting') {
          _interruption = result.phase == 'stopped'
              ? '任务已停止。已完成的单据会保留。'
              : '处理未完成，可稍后重试。';
        }
      });
      if (result.phase == 'waiting') {
        // TaskHub has just checked this batch against the current ledger.
        unawaited(_changed(result.drafts, persist: false));
      }
    } catch (_) {
      if (mounted) setState(() => _interruption = '暂时无法准备原件，请检查文件和存储空间。');
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Widget _progress() => ListenableBuilder(
    listenable: hub,
    builder: (context, _) {
      final task =
          hub.pending.where((t) => t.id == _task?.id).firstOrNull ?? _task;
      final total = task?.files.length ?? widget.files.length;
      final count = task?.done ?? 0;
      return GlassPageScaffold(
        tint: const Color(0xFF9EB6FF),
        light: const Color(0xFFA2E6EC),
        appBar: const HyperBar(
          title: Text('处理单据'),
          actions: [
            AssistantRules(
              title: '后台处理规则',
              paragraphs: ['可以离开本页。助手将按你的保存设置处理，需要核对的单据会留在待办。'],
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                _interruption ??
                    (task == null
                        ? '正在准备本机副本'
                        : task.phase == 'checking'
                        ? '正在检查重复项'
                        : '已识别 $count / $total 份'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              if (_interruption == null)
                HyperProgress.line(
                  value: task == null || total == 0 ? null : count / total,
                ),
              const SizedBox(height: 16),
              if (_interruption == null && task != null)
                HyperAction(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('后台继续处理'),
                ),
              if (_interruption != null)
                HyperAction(
                  onPressed: () => _prepare(task ?? widget.resume),
                  child: const Text('继续核对'),
                ),
              if (task != null && _interruption == null)
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => hub.stop(task.id),
                  child: const Text('停止处理'),
                ),
            ],
          ),
        ),
      );
    },
  );

  void _invalidate() => setState(() {
    generation++;
    snapshot = null;
  });

  @override
  void dispose() {
    LedgerCoordinator.restored.removeListener(_invalidate);
    super.dispose();
  }

  late final files = [...widget.files];
  List<IntakeDraft> drafts = const [];
  List<PairPreview> suggestions = const [];
  Map<int, PairChoice> get selected => _selection.selected;
  int generation = 0;
  bool searching = false;
  AssistantJournal get journal => widget.journal;
  LedgerSnapshot? snapshot;
  bool committing = false;
  IntakeRequest get instruction => IntakeRequest(widget.request);
  bool get onlyInvoices => instruction.onlyInvoices;
  bool get previewOnly => instruction.previewOnly;
  bool get duplicatesOnly => instruction.duplicatesOnly;
  int get ready =>
      drafts.where((d) => d.canSave && (!onlyInvoices || d.isInvoice)).length;

  String? warning;

  Future<void> _manual(AssistantAttachment file) async {
    final draft = drafts.where((e) => e.path == file.path).firstOrNull;
    final attachment = draft == null
        ? file
        : AssistantAttachment.reviewed(draft);
    final revision = LedgerCoordinator.revision;
    final consumed = await openAssistantAttachment(context, attachment);
    if (!mounted) return;
    if (!consumed) {
      if (revision != LedgerCoordinator.revision) setState(() => _refresh++);
      return;
    }
    final left = files
        .where((e) => e.path != file.path)
        .map((e) => e.path)
        .toSet();
    await _finish(left);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _finish(Set<String> remaining) async {
    final task = _task;
    if (task == null) return;
    try {
      await hub.finish(task, remaining);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '已保存，待办请在助手中重新核对。');
    }
  }

  Future<void> _changed(List<IntakeDraft> items, {bool persist = true}) async {
    if (!mounted) return;
    final ticket = ++generation;
    setState(() {
      _selection.clearVisible();
      snapshot = null;
      drafts = List.unmodifiable(items);
      suggestions = const [];
      warning = null;
      searching = linking || !duplicatesOnly && items.any((d) => d.canSave);
    });
    if (persist && items.isNotEmpty && _task != null) {
      try {
        await hub.edit(_task!, items);
      } catch (_) {
        if (mounted && generation == ticket) {
          setState(() {
            warning = '无法保留本次修改，请重新核对。';
            searching = false;
          });
        }
        return;
      }
    }
    if (!mounted || generation != ticket || !searching) return;
    try {
      final before = await journal.snapshot();
      final result = linking
          ? await journal.savedPreview(widget.links!)
          : onlyInvoices
          ? <PairPreview>[]
          : await PairReview(database: journal.database).preview(drafts);
      final automatic = previewOnly || linking
          ? <int, PairChoice>{}
          : await journal.preselect(result);
      if (mounted && generation == ticket) {
        setState(() {
          _selection.refresh(result, automatic, drafts);
          suggestions = result;
          snapshot = before;
        });
      }
    } catch (error) {
      if (mounted && generation == ticket) {
        setState(
          () => warning = linking && error is JournalConflict
              ? '待关联的发票已变化，请返回助手重新选择。'
              : '暂时无法检查历史关联，请重新核对。',
        );
      }
    } finally {
      if (mounted && generation == ticket) setState(() => searching = false);
    }
  }

  Future<void> _save() async {
    final current = snapshot;
    if (current == null ||
        committing ||
        previewOnly ||
        (linking ? selected.isEmpty : ready == 0)) {
      return;
    }
    final ticket = generation;
    final plan = JournalPlan(
      snapshot: current,
      batch: _task?.id,
      branch: widget.branch,
      turn: widget.turn,
      drafts: drafts,
      selected: selected,
      onlyInvoices: onlyInvoices,
      preselected: _preselected,
      reviewBatch: widget.links?.id,
      reviewed: true,
    );
    final previews = suggestions;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        title: Text(linking ? '确认本次关联？' : '确认本次入库？'),
        scrollable: true,
        content: PairSaveSummary(plan: plan, previews: previews),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('再核对'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认保存'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || committing || ticket != generation) {
      return;
    }
    setState(() {
      committing = true;
      warning = null;
    });
    try {
      await journal.commit(
        plan,
        cancelled: () => !mounted || ticket != generation,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          warning = error is JournalConflict
              ? error.message
              : '未能确认保存结果，请先查看操作历史。';
          snapshot = null;
          committing = false;
        });
      }
      return;
    }

    // The journal transaction succeeded. A stale view must never invite
    // another write, even if the user left or a refresh failed.
    if (!mounted || _instance != LedgerCoordinator.generation) return;
    widget.onCommitted(plan);
    await hub.refreshLinks();
    final consumed = plan.accepted.values.map((d) => d.path).toSet();
    await _finish(
      files.map((f) => f.path).where((p) => !consumed.contains(p)).toSet(),
    );
    if (!mounted) return;
    try {
      await refreshLedger(context);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '已保存，请下拉刷新账本。');
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _settings() async {
    final revision = LedgerCoordinator.revision;
    var changed = false;
    await openLearning(context, onChanged: () => changed = true);
    if (!mounted || committing) return;
    if (!linking && revision != LedgerCoordinator.revision) {
      setState(() => _refresh++);
    } else if (changed || revision != LedgerCoordinator.revision) {
      await _changed(drafts, persist: false);
    }
  }

  bool _askingToLeave = false;
  bool get _hasChoices => selected.keys.any((k) => !_preselected.contains(k));

  Future<bool> _confirmDiscard(
    String title,
    String message,
    String action,
  ) async {
    if (_askingToLeave || committing) return false;
    _askingToLeave = true;
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => GlassAlertDialog(
          title: Text(title),
          scrollable: true,
          content: Text(message),
          actions: [
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('继续核对'),
            ),
            HyperAction(
              backgroundColor: Theme.of(dialog).colorScheme.error,
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(action),
            ),
          ],
        ),
      );
      return ok == true &&
          mounted &&
          !committing &&
          _instance == LedgerCoordinator.generation;
    } finally {
      _askingToLeave = false;
    }
  }

  Future<void> _leaveReview() async {
    if (!_hasChoices) return;
    final ok = await _confirmDiscard(
      '放弃已选关联？',
      '${selected.length} 张发票的选择不会保存。待办和已入账的单据会保留。',
      '放弃选择',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _dismissReview() async {
    final batch = widget.links;
    if (batch == null || selected.isNotEmpty || searching || warning != null) {
      return;
    }
    final ok = await _confirmDiscard(
      '移除 ${batch.invoices.length} 张发票的提醒？',
      [
        for (final i in batch.invoices.values)
          '#${i.id}  ${i.sellerName}  ¥${i.totalAmount.toStringAsFixed(2)}',
        '发票保留在账本，关联保持不变。',
      ].join('\n'),
      '移除提醒',
    );
    if (!ok || !mounted || selected.isNotEmpty) return;
    setState(() => committing = true);
    try {
      await journal.dismissLinks(batch);
      await hub.refreshLinks();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      await hub.refreshLinks();
      if (mounted) {
        setState(() {
          committing = false;
          snapshot = null;
          warning = '无法移除提醒，请返回助手重新核对。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      _instance != LedgerCoordinator.generation
      ? GlassPageScaffold(
          tint: const Color(0xFF9EB6FF),
          light: const Color(0xFFA2E6EC),
          appBar: HyperBar(title: const Text('核对已结束')),
          body: const Center(child: Text('账本已还原，请重新选择单据。')),
        )
      : _receipt != null
      ? GlassPageScaffold(
          tint: const Color(0xFF9EB6FF),
          light: const Color(0xFFA2E6EC),
          appBar: HyperBar(title: const Text('已自动保存')),
          body: const Center(child: Text('可返回助手查看本批回执和待办。')),
        )
      : _processing || _interruption != null
      ? _progress()
      : PopScope(
          canPop: !committing && !_hasChoices,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && !committing) unawaited(_leaveReview());
          },
          child: AbsorbPointer(
            absorbing: committing,
            child: GlassPageScaffold(
              tint: const Color(0xFF9EB6FF),
              light: const Color(0xFFA2E6EC),
              appBar: HyperBar(
                title: Text(
                  linking
                      ? '核对关联'
                      : duplicatesOnly
                      ? '本机查重'
                      : previewOnly
                      ? '预览单据'
                      : onlyInvoices
                      ? '核对发票'
                      : '核对单据',
                ),
                actions: [
                  AssistantRules(
                    title: '核对规则',
                    paragraphs: [
                      if (!linking && widget.request.trim().isNotEmpty)
                        '本次指令\n${widget.request}',
                      if (duplicatesOnly)
                        '仅在本机比对同批文件和已有单据。缺少单号或金额等字段时，部分重复线索无法判断。'
                      else if (previewOnly)
                        '本次只预览，不会批量入库。'
                      else if (onlyInvoices)
                        '本次仅保存发票，订单保留在草稿中。',
                      if (!duplicatesOnly && !onlyInvoices)
                        '可对照单笔和合并开票。没有选中组合的发票会保留待关联状态。',
                      if (!previewOnly) '在本页核对后，只有你确认保存的关联才会写入账本。',
                    ],
                  ),
                  HyperIconAction(
                    tooltip: '自动保存与关联',
                    onPressed: _settings,
                    icon: const HyperIcon(Icons.tune_rounded),
                  ),
                ],
              ),
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (linking || !duplicatesOnly && files.length > 1) ...[
                        Text(
                          linking
                              ? '已选 ${selected.length} / ${widget.links!.invoices.length} 张发票'
                              : previewOnly
                              ? '${files.length} 份原件'
                              : '${files.length} 份原件 · $ready 份可保存',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                      ],
                      if (!linking)
                        IntakePreview(
                          key: const ValueKey('intake-preview'),
                          files: List.unmodifiable(files),
                          initialDrafts: drafts,
                          duplicatesOnly: duplicatesOnly,
                          onlyInvoices: onlyInvoices && !previewOnly,
                          refresh: _refresh,
                          onChanged: _changed,
                          onManual: _manual,
                        ),
                      if (searching) ...[
                        const HyperProgress.line(),
                        const Text('正在本机核对历史关联…'),
                      ],
                      if (warning != null) ...[
                        Text(warning!),
                        HyperAction(
                          tone: HyperTone.text,
                          onPressed: () => _changed(drafts),
                          child: const Text('重新核对'),
                        ),
                      ],
                      if (suggestions.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        if (!linking)
                          Text(
                            '可能的关联',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        for (final item in suggestions)
                          PairReviewCard(
                            key: ObjectKey(item),
                            preview: item,
                            selection: _selection,
                            onToggle: previewOnly
                                ? null
                                : (choice) => setState(
                                    () => _selection.toggle(
                                      item.invoice,
                                      choice,
                                      drafts,
                                    ),
                                  ),
                          ),
                      ],
                      if (snapshot != null &&
                          !searching &&
                          (linking ? selected.isNotEmpty : ready > 0) &&
                          !previewOnly) ...[
                        const SizedBox(height: 18),
                        HyperAction(
                          icon: const HyperIcon(Icons.check_rounded),
                          onPressed: committing ? null : _save,
                          child: Text(
                            committing
                                ? '正在保存…'
                                : linking
                                ? '确认关联 ${selected.length} 张发票'
                                : '核对并保存 $ready 份',
                          ),
                        ),
                      ],
                      if (linking &&
                          !searching &&
                          !committing &&
                          warning == null &&
                          selected.isEmpty) ...[
                        if (suggestions.isEmpty)
                          const Text('暂无可核对的发票，请检查关联状态。'),
                        HyperAction(
                          tone: HyperTone.text,
                          onPressed: _dismissReview,
                          child: const Text('移除此批提醒'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
}
