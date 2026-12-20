import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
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
import '../../../core/utils/date_formatter.dart';
import '../../../data/services/ledger_coordinator.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import 'assistant_attachments.dart';
import 'assistant_refresh.dart';
import 'assistant_rules.dart';
import 'intake_preview.dart';
import 'learning_screen.dart';

class ReviewDesk extends StatefulWidget {
  const ReviewDesk({
    super.key,
    required this.files,
    required this.request,
    required this.onConsumed,
    required this.branch,
    required this.turn,
    required this.onCommitted,
    this.resume,
    this.links,
    this.onSaved,
  });
  final List<AssistantAttachment> files;
  final String request;
  final ValueChanged<String> onConsumed, onCommitted;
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

  final hub = TaskHub.instance;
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
      final saved = widget.onSaved;
      final owner = ProviderScope.containerOf(context, listen: false);
      final routeContext = context;
      final result = await hub.submit(
        files: widget.files,
        branch: widget.branch,
        turn: widget.turn,
        request: widget.request,
        resume: previous,
        onSaved: (receipt) {
          if (_instance != LedgerCoordinator.generation) return;
          _receipt = receipt;
          unawaited(refreshLedger(routeContext, owner: owner));
          saved?.call(receipt);
        },
        onReady: (task) {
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
  final journal = AssistantJournal();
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
          : await const PairReview().preview(drafts);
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
    } catch (_) {
      if (mounted && generation == ticket) {
        setState(() => warning = '暂时无法检查历史关联，请重新核对。');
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
    final n = plan.accepted.values.where((item) => item.isInvoice).length;
    final links = selected.values.fold<int>(0, (s, c) => s + c.orders.length);
    final remaining = drafts.length - ready;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        title: Text(linking ? '确认本次关联？' : '确认本次入库？'),
        scrollable: true,
        content: Text(
          [
            if (linking)
              '为已保存的发票建立 $links 条关联。'
            else
              '新增 ${ready - n} 笔订单、$n 张发票，建立 $links 条关联。',
            if (_preselected.isNotEmpty)
              '其中有 ${_preselected.length} 张发票按店铺授权预选。',
            if (remaining > 0) '另外 $remaining 份将保留在草稿中。',
            if (links > 0) '只关联本页选中的组合。人工选择将用于本机核对匹配准确性。',
            '可在 30 天内从操作历史撤销。后续手工修改受保护。',
          ].join('\n'),
        ),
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
      final batch = await journal.commit(
        plan,
        cancelled: () => !mounted || ticket != generation,
      );
      if (!mounted) return;
      widget.onCommitted(batch);
      await hub.refreshLinks();
      final consumed = plan.accepted.values.map((d) => d.path).toSet();
      await _finish(
        files
            .map((f) => f.path)
            .where((path) => !consumed.contains(path))
            .toSet(),
      );
      if (!mounted) return;
      await refreshLedger(context);
      if (mounted) Navigator.of(context).pop();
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
    }
  }

  String _money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';

  Widget _ticket(PairPreview item) {
    final bill = item.invoice;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${bill.key < 0 ? "附件 ${-bill.key}" : "已有发票"} · ${_money(bill.cents)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              [
                bill.name,
                DateFormatter.formatStorage(bill.date),
              ].where((s) => s.isNotEmpty).join('  '),
            ),
            const SizedBox(height: 8),
            if (item.hasHistoricalAlternative) const Text('已有订单中还有其他可能组合。'),
            if (!item.complete) const Text('搜索范围有限，尚未检查全部组合。'),
            if (_preselected.contains(bill.key))
              const Text('已按店铺授权预选，点按组合可取消。'),
            if (item.historyConflict) const Text('历史销售方对应多家店，请核对门店。'),
            if (item.overlap) const Text('其他发票也有相同候选，订单只能选择一次。'),
            if (item.choices.isEmpty) const Text('没有找到合适的订单，可先保留待关联状态。'),
            for (final option in item.choices) _option(bill, option),
          ],
        ),
      ),
    );
  }

  Widget _option(PairItem bill, PairChoice choice) {
    final conflict = _selection.owner(bill.key, choice) != null;
    final chosen = selected[bill.key] == choice;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    void select() => setState(() => _selection.toggle(bill, choice, drafts));
    final evidence = [
      if (choice.history > 0) '历史关联 ${choice.history} 张发票',
      if (choice.typical) '同笔数、同差额',
      if (choice.evidence) '原文可开票额或实际配送费吻合' else if (choice.gap > 0) '差额原因待核实',
      if (conflict) '已选入其他组合',
    ];
    return AppCard(
      onTap: conflict ? null : select,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
      backgroundColor: chosen
          ? colors.primary.withValues(alpha: .08)
          : colors.surfaceContainerLow,
      borderSide: chosen
          ? BorderSide(color: colors.primary.withValues(alpha: .35))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${choice.orders.first.name} · ${choice.orders.length} 笔',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (conflict)
                const HyperIcon(Icons.lock_outline)
              else
                HyperCheck(value: chosen, onChanged: (_) => select()),
            ],
          ),
          for (final o in choice.orders)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              children: [
                Text(
                  '${o.key < 0 ? "附件 ${-o.key}" : "订单 #${o.key}"}  ${DateFormatter.formatStorage(o.date)}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(_money(o.cents), style: theme.textTheme.bodyMedium),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            '实付 ${_money(bill.cents + choice.gap)} · 差额 ${_money(choice.gap)}',
            style: theme.textTheme.titleSmall?.copyWith(
              color: chosen ? colors.primary : colors.onSurface,
            ),
          ),
          if (evidence.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                evidence.join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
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

  Future<void> _dismissReview() async {
    try {
      await journal.dismissLinks(widget.links!);
      await hub.refreshLinks();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '待办已变化，请返回助手重新核对。');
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
          canPop: !committing,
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
                              ? '已保存 · ${selected.length} 张已选'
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
                        Text(
                          '可能的关联',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        for (final item in suggestions) _ticket(item),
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
                      if (linking && !searching && !committing) ...[
                        if (suggestions.isEmpty)
                          const Text('暂无可核对的发票，请检查关联状态。'),
                        HyperAction(
                          tone: HyperTone.text,
                          onPressed: _dismissReview,
                          child: const Text('保留现状，移除此提醒'),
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
