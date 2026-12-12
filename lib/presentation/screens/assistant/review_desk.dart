import 'package:material_ui/material_ui.dart';
import '../../../application/assistant/assistant_attachment.dart';
import '../../../application/assistant/intake.dart';
import '../../../application/assistant/pair_review.dart';
import '../../../application/assistant/pairing.dart';
import '../../../core/utils/date_formatter.dart';
import 'assistant_attachments.dart';
import 'intake_preview.dart';

class ReviewDesk extends StatefulWidget {
  const ReviewDesk({
    super.key,
    required this.files,
    required this.request,
    required this.onConsumed,
  });
  final List<AssistantAttachment> files;
  final String request;
  final ValueChanged<String> onConsumed;

  @override
  State<ReviewDesk> createState() => _ReviewDeskState();
}

class _ReviewDeskState extends State<ReviewDesk> {
  late final files = [...widget.files];
  List<IntakeDraft> drafts = const [];
  List<PairPreview> suggestions = const [];
  final selected = <int, PairChoice>{};
  int generation = 0;
  bool searching = false;
  String? warning;

  bool get duplicatesOnly => RegExp('只查重|仅查重|仅检查重复').hasMatch(widget.request);

  Future<void> _manual(AssistantAttachment file) async {
    if (!await openAssistantAttachment(context, file) || !mounted) return;
    widget.onConsumed(file.path);
    files.removeWhere((e) => e.path == file.path);
    if (files.isEmpty) {
      Navigator.pop(context);
      return;
    }
    _changed([]);
  }

  Future<void> _changed(List<IntakeDraft> items) async {
    if (!mounted) return;
    final ticket = ++generation;
    setState(() {
      selected.clear();
      drafts = List.unmodifiable(items);
      suggestions = const [];
      warning = null;
      searching = !duplicatesOnly && items.any((d) => d.canSave);
    });
    if (!searching) return;
    try {
      final result = await const PairReview().preview(drafts);
      if (mounted && generation == ticket) setState(() => suggestions = result);
    } catch (_) {
      if (mounted && generation == ticket) {
        setState(() => warning = '暂时无法检查历史关联，请重新核对。');
      }
    } finally {
      if (mounted && generation == ticket) setState(() => searching = false);
    }
  }

  String _money(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';

  Widget _ticket(PairPreview item) {
    final bill = item.invoice;
    return Card(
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
            if (!item.complete) const Text('搜索范围有限，尚未检查全部组合。'),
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
    final conflict = selected.entries.any(
      (entry) =>
          entry.key != bill.key &&
          entry.value.orders.any(
            (o) => choice.orders.any((c) => c.key == o.key),
          ),
    );
    final chosen = selected[bill.key] == choice;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: chosen
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: conflict
              ? null
              : () => setState(() {
                  if (chosen) {
                    selected.remove(bill.key);
                  } else {
                    selected[bill.key] = choice;
                  }
                }),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${choice.orders.first.name} · ${choice.orders.length} 笔',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    Icon(
                      conflict
                          ? Icons.lock_outline
                          : chosen
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                for (final o in choice.orders)
                  Text(
                    '${o.key < 0 ? "附件 ${-o.key}" : "订单 #${o.key}"}  ${DateFormatter.formatStorage(o.date)}  ${_money(o.cents)}',
                  ),
                const SizedBox(height: 6),
                Text(
                  '实付 ${_money(bill.cents + choice.gap)} · 差额 ${_money(choice.gap)}',
                ),
                Text(
                  [
                    if (choice.history > 0) '历史关联 ${choice.history} 张发票',
                    if (choice.typical) '同笔数、同差额',
                    if (choice.evidence)
                      '原文可开票额或实际配送费吻合'
                    else if (choice.gap > 0)
                      '差额原因待核实',
                    if (conflict) '已选入其他组合',
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(duplicatesOnly ? '本机查重' : '核对单据')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${files.length} 份原件 · 预览不会改动账本',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (widget.request.isNotEmpty)
              Text(
                widget.request,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 12),
            IntakePreview(
              key: const ValueKey('intake-preview'),
              files: List.unmodifiable(files),
              initialDrafts: drafts,
              onChanged: _changed,
              onManual: _manual,
            ),
            if (searching) ...[
              const LinearProgressIndicator(),
              const Text('正在本机核对历史关联…'),
            ],
            if (warning != null) Text(warning!),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('可能的关联', style: Theme.of(context).textTheme.titleLarge),
              const Text('可对照单笔和合并开票，点选组合仅供核对。'),
              for (final item in suggestions) _ticket(item),
            ],
          ],
        ),
      ),
    ),
  );
}
