import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/learning.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';

import 'assistant_rules.dart';

Future<void> openLearning(BuildContext context) async {
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute(builder: (_) => const LearningScreen()));
  await TaskHub.instance.refreshSettings();
}

class LearningScreen extends StatefulWidget {
  const LearningScreen({super.key, this.learning});
  final AssistantLearning? learning;

  @override
  State<LearningScreen> createState() => _LearningScreenState();
}

class _LearningScreenState extends State<LearningScreen> {
  late final _learning = widget.learning ?? AssistantLearning();
  final _filter = TextEditingController();
  LearningState? _state;
  String? _selected;
  String? _error;
  int _ticket = 0;
  int _revision = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.restored.addListener(_invalidate);
    _reload();
  }

  @override
  void dispose() {
    LedgerCoordinator.restored.removeListener(_invalidate);
    _filter.dispose();
    super.dispose();
  }

  void _invalidate() {
    _ticket++;
    _filter.clear();
    setState(() {
      _state = null;
      _selected = null;
      _busy = false;
      _error = '账本已还原，请重新载入设置。';
    });
  }

  Future<void> _reload() async {
    final ticket = ++_ticket;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final state = await _learning.load();
      if (!mounted || ticket != _ticket) return;
      _state = state;
      _revision = LedgerCoordinator.revision;
      if (!state.sellers.any((s) => s.seller == _selected)) _selected = null;
    } catch (_) {
      if (!mounted || ticket != _ticket) return;
      _state = null;
      _selected = null;
      _error = '暂时无法读取设置，请重试。';
    } finally {
      if (mounted && ticket == _ticket) setState(() => _busy = false);
    }
  }

  Future<void> _change(
    Future<void> Function() action, {
    String? title,
    String? detail,
    String? confirm,
    bool destructive = false,
  }) async {
    if (_busy || _state == null) return;
    final ticket = _ticket;
    setState(() => _busy = true);
    try {
      if (title != null) {
        final accepted = await showGlassContentBottomSheet<bool>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(sheet).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  Text(detail!),
                  const SizedBox(height: 20),
                  HyperAction(
                    onPressed: () => Navigator.pop(sheet, true),
                    backgroundColor: destructive
                        ? Theme.of(sheet).colorScheme.error
                        : null,
                    child: Text(confirm!),
                  ),
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
          ),
        );
        if (accepted != true || !mounted || ticket != _ticket) return;
      }
      if (_revision != LedgerCoordinator.revision) {
        AppNotice.warning(context, '账本已有变化，请重新核对。');
      } else {
        await action();
      }
    } catch (_) {
      if (mounted && ticket == _ticket) {
        AppNotice.warning(context, '未能完成设置，请核对当前状态。');
      }
    } finally {
      if (mounted && ticket == _ticket) await _reload();
    }
  }

  void _autoSave(bool enabled) {
    if (!enabled) {
      _change(() => _learning.setAutoSave(false));
      return;
    }
    _change(
      () => _learning.setAutoSave(true),
      title: '允许以后自动保存？',
      detail:
          '今后向助手新发附件时，内容明确的单据可以直接写入账本。需要核对的留在待办。你本轮提出的要求优先，当前批次和旧待办不会自动提交。此设置不授权上传附件。',
      confirm: '允许自动保存',
    );
  }

  void _authorize(SellerLearning seller, bool value) {
    if (!value) {
      _change(() => _learning.enable(seller, false));
      return;
    }
    if (!seller.eligible || seller.shop == null) return;
    _change(
      () => _learning.enable(seller, true),
      title: '允许这家店自动关联？',
      detail:
          '只允许将销售方“${seller.seller}”的发票与店铺“${seller.shop}”的订单关联。证据充分且只有一组订单符合时才会采用。自动保存关闭时只会在预览中预选，仍需你确认后写入。',
      confirm: '授权这家店',
    );
  }

  void _verify(PairHistory history) {
    final bill = history.invoice;
    final undo = history.trusted;
    _change(
      () => _learning.verify(history, !undo),
      title: undo ? '撤销这张发票的核实？' : '确认整组订单都正确？',
      detail: undo
          ? '将移除发票 #${bill.key} 的核实标记和对照样本，并关闭这家销售方的自动关联授权。原发票和订单关联会保留。'
          : '发票 #${bill.key} 对应“${history.shop}”的 ${history.orders.length} 笔订单。请确认没有漏单或多选。这次核实只用于本机学习，店铺授权需单独开启。',
      confirm: undo ? '确认撤销核实' : '确认核实',
    );
  }

  void _clear() => _change(
    _learning.clear,
    title: '清空全部学习记录？',
    detail: '将清除店铺核实标记、对照样本、配送费与可开票金额依据、自动关联授权。这一步无法撤回。订单、发票、原有关联和自动保存开关会保留。',
    confirm: '确认清空',
    destructive: true,
  );

  void _back() {
    if (_busy) return;
    if (_selected != null) {
      setState(() => _selected = null);
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final seller = state?.sellers
        .where((s) => s.seller == _selected)
        .firstOrNull;
    return PopScope(
      canPop: !_busy && _selected == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selected != null) _back();
      },
      child: GlassPageScaffold(
        tint: const Color(0xFF9EB6FF),
        light: const Color(0xFFA2E6EC),
        appBar: HyperBar(
          leading: HyperBack(onPressed: _back),
          title: Text(seller == null ? '自动保存与关联' : '核对店铺'),
          actions: [
            if (seller == null)
              const AssistantRules(
                title: '自动保存与关联规则',
                paragraphs: [
                  '只处理新发且内容明确的单据。需要核对的留在待办。',
                  '优先执行本轮的“先看看”“只查重”或“先存票”等要求。已保存的操作可在操作历史中撤销。',
                  '核实销售方与店铺的历史关联后，可以逐店授权。有多种可能时，助手仍会请你核对。',
                ],
              )
            else
              const AssistantRules(
                title: '授权条件',
                paragraphs: [
                  '同店需要多日的可信发票，并逐类验证单开、合开和金额差异。仅凭金额接近不会自动关联。',
                  '自动保存关闭时，已授权的店铺也只在预览中预选，仍需你确认。',
                ],
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: state == null
                  ? _unavailable()
                  : HyperRefresh(
                      onRefresh: () async {
                        if (!_busy) await _reload();
                      },
                      child: seller == null
                          ? _overview(state)
                          : _details(state, seller),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _unavailable() {
    if (_error == null) return const Center(child: HyperProgress());
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            HyperAction(
              tone: HyperTone.text,
              onPressed: _reload,
              child: const Text('重新载入'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overview(LearningState state) {
    final query = _filter.text.trim().toLowerCase();
    final search = state.sellers.length > 5;
    final sellers = !search || query.isEmpty
        ? state.sellers
        : state.sellers
              .where(
                (s) =>
                    s.seller.toLowerCase().contains(query) ||
                    (s.shop ?? '').toLowerCase().contains(query),
              )
              .toList();
    final text = Theme.of(context).textTheme;
    return ListView.builder(
      key: const PageStorageKey('learning-overview'),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: sellers.length + 1,
      itemBuilder: (_, index) {
        if (index > 0) return _seller(sellers[index - 1]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppCard(
              semanticContainer: false,
              padding: EdgeInsets.zero,
              margin: EdgeInsets.zero,
              child: HyperToggleRow(
                title: Text('以后发附件就保存', style: text.titleMedium),
                value: state.autoSave,
                onChanged: _busy ? null : _autoSave,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('按历史自动关联', style: text.titleMedium),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: _busy ? null : _clear,
                  foregroundColor: Theme.of(context).colorScheme.error,
                  child: const Text('清空学习记录'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (search)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppTextField(
                  textInputAction: TextInputAction.search,
                  controller: _filter,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  enableSuggestions: false,
                  prefixIcon: HyperIcon(Icons.search),
                  hint: '搜索销售方或店铺',
                  onChanged: (_) => setState(() {}),
                ),
              ),
            if (sellers.isEmpty)
              AppCard(
                child: Text(
                  state.sellers.isEmpty
                      ? '关联订单和发票后，这里会显示可核对的店铺。'
                      : '没有找到匹配的店铺。',
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _seller(SellerLearning seller) {
    final theme = Theme.of(context);
    return AppCard(
      key: ValueKey(seller.seller),
      onTap: _busy
          ? null
          : () {
              FocusScope.of(context).unfocus();
              setState(() => _selected = seller.seller);
            },
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(seller.seller, style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const HyperIcon(Icons.storefront_outlined, size: 17),
                    Text(seller.shop ?? '店铺待核对'),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${seller.enabled
                      ? '已授权'
                      : seller.eligible
                      ? '可授权'
                      : '仅推荐'} · 已核实 ${seller.trusted} 张',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: seller.enabled
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const HyperIcon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }

  Widget _details(LearningState state, SellerLearning seller) {
    final text = Theme.of(context).textTheme;
    return ListView.builder(
      key: PageStorageKey(('history', seller.seller)),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: seller.history.length + 1,
      itemBuilder: (_, index) {
        if (index > 0) return _evidence(seller.history[index - 1]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppCard(
              semanticContainer: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(seller.seller, style: text.titleMedium),
                  const SizedBox(height: 6),
                  Text(seller.shop ?? '暂未确定唯一店铺'),
                  HyperToggleRow(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('按历史自动关联'),
                    value: seller.enabled,
                    onChanged: _busy || !seller.enabled && !seller.eligible
                        ? null
                        : (value) => _authorize(seller, value),
                  ),
                  Text(seller.reason),
                  if (!state.autoSave) const Text('自动保存已关闭。授权后只在预览中预选，仍需你确认。'),
                  const HyperDivider(height: 26),
                  Text(
                    '近 180 天已核实 ${seller.trusted} 张发票',
                    style: text.titleSmall,
                  ),
                  Text(
                    '预览 ${seller.previews} 次，其中 ${seller.needsReview} 次需要核对。',
                  ),
                  Text(
                    '人工选择 ${seller.samples} 次，其中 ${seller.correct} 次与推荐的整组订单一致。',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '历史关联 · ${seller.history.length} 张发票',
                style: text.titleMedium,
              ),
            ),
          ],
        );
      },
    );
  }

  String _money(int cents) => DateFormatter.formatAmount(cents / 100);

  Widget _evidence(PairHistory history) {
    final bill = history.invoice;
    final total = history.orders.fold(
      0,
      (int sum, PairItem order) => sum + order.cents,
    );
    final gap = total - bill.cents;
    final theme = Theme.of(context);
    final valid = history.trusted || _learning.canVerify(history);
    return AppCard(
      key: ValueKey(bill.key),
      semanticContainer: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '发票 #${bill.key} · ${_money(bill.cents)}',
            style: theme.textTheme.titleMedium,
          ),
          Text(
            '开票 ${DateFormatter.formatStorage(bill.date)} · ${history.trusted ? '已核实' : '待核实'}',
          ),
          const HyperDivider(height: 24),
          for (final order in history.orders) ...[
            Text(
              '订单 #${order.key} · ${order.name.isEmpty ? '店铺不明' : order.name}',
            ),
            Text(
              [
                DateFormatter.formatStorage(order.date),
                '实付 ${_money(order.cents)}',
                if (order.delivery case final fee?) '实付配送费 ${_money(fee)}',
                if (order.billable case final amount?) '可开票 ${_money(amount)}',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
          ],
          Text(
            '共 ${history.orders.length} 笔，实付 ${_money(total)}，差额 ${_money(gap)}',
          ),
          if (!valid)
            Text(
              history.shop == null
                  ? '店铺不明或涉及多家店，请先在账本中核对原有关联。'
                  : '开票日期或实付金额有疑问，请先在账本中核对原始记录。',
            ),
          if (valid)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: HyperAction(
                tone: HyperTone.text,
                onPressed: _busy ? null : () => _verify(history),
                child: Text(history.trusted ? '撤销核实' : '核实这张发票'),
              ),
            ),
        ],
      ),
    );
  }
}
