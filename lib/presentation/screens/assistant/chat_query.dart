import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/journal.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_press.dart';
import '../../widgets/common/app_notice.dart';
import 'chat_tool_cards.dart';

bool _isQuery(ChatEntry entry) =>
    entry.isTool &&
    !entry.hasLedgerChange &&
    const {
      'orders_search',
      'invoices_search',
      'seller_history',
      'read_attachment',
    }.contains(entry.data['tool']);

/// Group only the loaded timeline. A page boundary is not a conversation
/// boundary, so a run split across pages joins when older messages arrive.
List<List<ChatEntry>> groupChatQueries(List<ChatEntry> entries) {
  final rows = <List<ChatEntry>>[];
  for (final entry in entries) {
    final previous = rows.lastOrNull?.last;
    if (previous != null &&
        _isQuery(entry) &&
        _isQuery(previous) &&
        DateUtils.isSameDay(previous.time, entry.time)) {
      rows.last.add(entry);
    } else {
      rows.add([entry]);
    }
  }
  return rows;
}

class ChatQuery extends StatefulWidget {
  const ChatQuery({
    super.key,
    required this.entries,
    required this.bottomClearance,
    required this.onFile,
    this.onAllResults,
  }) : assert(entries.length > 0);

  final List<ChatEntry> entries;
  ChatEntry get entry => entries.first;
  final double bottomClearance;
  final ValueChanged<ChatData> onFile;
  final Future<ChatData> Function(ChatEntry)? onAllResults;

  @override
  State<ChatQuery> createState() => _ChatQueryState();
}

class _ChatQueryState extends State<ChatQuery>
    with AutomaticKeepAliveClientMixin {
  bool _expanded = false;
  bool _reading = false;

  @override
  bool get wantKeepAlive => _expanded;

  String get _tool => widget.entry.data['tool'] ?? '';
  bool get _invoice => _tool == 'invoices_search';
  bool get _shops => _tool == 'seller_history';
  ChatData get _args => widget.entry.data['args'] ?? const <String, dynamic>{};
  ChatData get _result =>
      widget.entry.data['result'] ?? const <String, dynamic>{};

  void _toggle() {
    // The reversed feed expands upwards. Anchor the header, moving it only
    // enough to keep the revealed cards above the floating composer.
    final scroll = Scrollable.maybeOf(context);
    final top = (context.findRenderObject() as RenderBox)
        .localToGlobal(Offset.zero)
        .dy;
    setState(() => _expanded = !_expanded);
    updateKeepAlive();
    if (scroll == null || scroll.axisDirection != AxisDirection.up) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.mounted) return;
      final box = context.findRenderObject() as RenderBox;
      final viewport = scroll.context.findRenderObject() as RenderBox;
      final start = viewport.localToGlobal(Offset.zero).dy + 12;
      final bottom = viewport.localToGlobal(Offset(0, viewport.size.height)).dy;
      final desired = _expanded
          ? (bottom - widget.bottomClearance - box.size.height).clamp(
              start,
              top < start ? start : top,
            )
          : top;
      final delta = desired - box.localToGlobal(Offset.zero).dy;
      final pos = scroll.position;
      final target = (pos.pixels + delta).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((target - pos.pixels).abs() > .5) pos.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final grouped = widget.entries.length > 1;
    final failed = widget.entries.any(
      (e) => e.data['result']?['error'] != null,
    );
    final color = failed
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final shops = _result['shops'];
    final label = grouped
        ? '执行了 ${widget.entries.length} 个查询操作'
        : _shops && shops is List
        ? '查询历史关联 · ${shops.length} 家店'
        : widget.entry.body;
    final file = _tool == 'read_attachment';
    final query = _isQuery(widget.entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: query ? _expanded : null,
          child: HyperPress(
            onTap: query ? _toggle : null,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 30),
              child: Row(
                children: [
                  HyperIcon(
                    failed
                        ? Icons.error_outline_rounded
                        : grouped
                        ? Icons.manage_search_rounded
                        : file
                        ? Icons.description_outlined
                        : Icons.search_rounded,
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    fit: grouped ? FlexFit.loose : FlexFit.tight,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: color),
                    ),
                  ),
                  if (query)
                    SizedBox(
                      width: grouped ? 28 : 48,
                      child: Center(
                        child: AnimatedRotation(
                          turns: _expanded ? -.25 : 0,
                          duration: AppMotion.adaptive(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.curve,
                          child: HyperIcon(
                            Icons.chevron_left,
                            size: 16,
                            color: _expanded && !failed
                                ? theme.colorScheme.primary
                                : color,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded && grouped)
          Container(
            margin: const EdgeInsets.only(left: 7.5, top: 5, bottom: 3),
            padding: const EdgeInsets.only(left: 15),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: AppEntityTokens.borderFor(context)),
              ),
            ),
            child: Column(
              spacing: 6,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in widget.entries)
                  ChatQuery(
                    key: ValueKey(entry.id),
                    entries: [entry],
                    bottomClearance: widget.bottomClearance,
                    onFile: widget.onFile,
                    onAllResults: widget.onAllResults,
                  ),
              ],
            ),
          )
        else if (_expanded)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (!file)
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(_filters(), style: theme.textTheme.bodyMedium),
                      if (_result['total_cents'] case num total
                          when (_result['count'] ?? 0) > 1)
                        Text(
                          '合计 ${chatAmount(total)}',
                          style: theme.textTheme.titleSmall,
                        ),
                    ],
                  ),
                if (_result['error'] case String message)
                  Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(color: color),
                  )
                else if (file)
                  _attachment()
                else
                  ..._results(theme),
              ],
            ),
          ),
      ],
    );
  }

  String _filters() {
    final args = _args;
    if (_shops) {
      return args['seller'] is String ? '销售方　${args['seller']}' : '历史关联';
    }
    final type = _invoice ? '发票' : '订单';
    final start = args['start_date'], end = args['end_date'];
    final min = args['min_cents'], max = args['max_cents'];
    final filters = [
      if (args['id'] case int id) '$type编号 #$id',
      if (args['name'] case String name) '${_invoice ? '销售方' : '商家'} $name',
      if (args['number'] case String number)
        '${_invoice ? '发票号码' : '订单号'} $number',
      if (start is String && end is String)
        start == end ? chatDate(start) : '${chatDate(start)} 至 ${chatDate(end)}'
      else if (start is String)
        '${chatDate(start)}起'
      else if (end is String)
        '截至${chatDate(end)}',
      if (min is num && max is num)
        min == max ? chatAmount(min) : '${chatAmount(min)} 至 ${chatAmount(max)}'
      else if (min is num)
        '不低于 ${chatAmount(min)}'
      else if (max is num)
        '不高于 ${chatAmount(max)}',
      if (args['linked'] == 'yes') '已关联',
      if (args['linked'] == 'no') '未关联',
      if (args['offset'] case int offset when offset > 0) '从第 ${offset + 1} 条起',
    ];
    return filters.isEmpty ? '全部$type' : filters.join(' · ');
  }

  Widget _attachment() {
    final file = _result;
    final pdf = file['pdf'] == true;
    final text = (file['text'] as String? ?? '').trim().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return ChatToolCard(
      icon: HyperIcon(
        pdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
        size: 18,
        color: Theme.of(context).colorScheme.primary,
      ),
      label: pdf ? 'PDF 文档' : '图片',
      name: file['name'],
      details: [
        if (text.isNotEmpty)
          text.length > 100 ? '${text.substring(0, 100)}…' : text
        else
          '未识别到文字',
        ...(file['warnings'] as List? ?? const []).whereType<String>(),
      ],
      onTap: file['file_id'] == null ? null : () => widget.onFile(file),
    );
  }

  Widget _card(ChatData row, [ValueChanged<String>? open]) {
    if (!_shops) {
      return ChatReceiptCard(record: row, invoice: _invoice, open: open);
    }
    return ChatToolCard(
      icon: HyperIcon(
        Icons.storefront,
        size: 18,
        color: Theme.of(context).colorScheme.primary,
      ),
      label: [
        if (row['invoice_count'] case int n) '$n 张发票',
        if (row['order_count'] case int n) '$n 笔订单',
      ].join(' · '),
      amount: row['paid_cents'] == null ? null : chatAmount(row['paid_cents']),
      name: row['shop_name'],
      details: [
        if (row['latest'] case String latest) '最近开票 ${chatDate(latest)}',
      ],
    );
  }

  List<Widget> _results(ThemeData theme) {
    final rows = (_result[_shops ? 'shops' : 'records'] as List? ?? const [])
        .cast<ChatData>();
    final count = _result['count'] as int? ?? rows.length;
    final paged =
        !_shops && (count > rows.length || _result['next_offset'] != null);
    return [
      if (rows.isEmpty)
        Text(
          count > 0
              ? '本页没有记录'
              : _shops
              ? '暂无历史关联'
              : '未查到匹配的${_invoice ? '发票' : '订单'}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      for (final row in rows.take(2)) _card(row),
      if (rows.length > 2 || paged && widget.onAllResults != null)
        HyperAction(
          tone: HyperTone.text,
          onPressed: _reading ? null : () => _showAll(rows, paged),
          child: Text(_reading ? '读取中…' : '查看全部'),
        ),
    ];
  }

  Future<void> _showAll(List<ChatData> rows, bool paged) async {
    // Fully saved results remain a snapshot. Only incomplete pages need a
    // fresh read, since orders can have changed since the conversation.
    final current = paged && widget.onAllResults != null;
    if (current) {
      setState(() => _reading = true);
      try {
        final result = await widget.onAllResults!(widget.entry);
        rows = (result['records'] as List).cast<ChatData>();
      } catch (_) {
        if (mounted) AppNotice.warning(context, '暂时无法读取账本');
        return;
      } finally {
        if (mounted) setState(() => _reading = false);
      }
    }
    if (!mounted || !_expanded) return;
    if (rows.isEmpty) {
      AppNotice.info(context, '当前账本中没有匹配的记录');
      return;
    }
    final type = _shops
        ? '历史关联'
        : _invoice
        ? '发票'
        : '订单';
    final unit = _shops
        ? '家店'
        : _invoice
        ? '张'
        : '笔';
    await showChatCards(
      context,
      title: '${current ? '当前' : ''}$type · ${rows.length} $unit',
      count: rows.length,
      itemBuilder: (i, open) => _card(rows[i], open),
    );
  }
}
