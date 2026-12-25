import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderSliverMultiBoxAdaptor;
import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/harness_tools.dart';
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
      'ledger_statistics',
      'get_record',
      'find_duplicates',
      'list_attachments',
      'retrieve_memory',
      'recall',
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

/// A reversed list measures new content from the bottom. Apply the part of
/// each size change that should go below the tapped row during viewport layout,
/// once the new scroll extents are known and before anything is painted.
class ChatScrollController extends ScrollController {
  ChatScrollController({super.initialScrollOffset});

  RenderSliverMultiBoxAdaptor? _timeline;

  void trackTimeline(BuildContext context) {
    if (context is SliverMultiBoxAdaptorElement) {
      _timeline = context.renderObject;
    }
  }

  // The total extent of a lazy list is an estimate. Measure a keyed message
  // already on screen instead, even if the reply moves from preview to history.
  void preserveReadingPosition() {
    final list = _timeline;
    if (list == null || !list.attached || positions.length != 1) return;
    final pos = position as _ChatPosition;
    if (!pos.hasContentDimensions || pos.pixels <= 0 || pos.anchor != null) {
      return;
    }
    final middle = pos.pixels + pos.viewportDimension / 2;
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      final offset = list.childScrollOffset(row);
      if (offset == null || list.indexOf(row) == 0) continue;
      if (offset > middle && pos.anchor != null) break;
      pos.anchor = (row, offset);
    }
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ChatPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    oldPosition: oldPosition,
  );
}

class _ChatPosition extends ScrollPositionWithSingleContext {
  _ChatPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.oldPosition,
  });

  double? pendingPixels;
  (RenderBox, double)? anchor;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    var requested = pendingPixels;
    pendingPixels = null;
    final saved = anchor;
    anchor = null;
    if (requested == null && saved != null) {
      final (row, oldOffset) = saved;
      final list = row.parent;
      if (row.attached && list is RenderSliverMultiBoxAdaptor) {
        final offset = list.childScrollOffset(row);
        if (offset != null) requested = pixels + (offset - oldOffset);
      }
    }
    if (requested != null && !isScrollingNotifier.value) {
      final target = requested.clamp(minScrollExtent, maxScrollExtent);
      if (target != pixels) {
        correctBy(target - pixels);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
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
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  bool _expanded = false;
  bool _reading = false;

  @override
  bool get wantKeepAlive => _expanded || _reveal.value > 0;

  final _content = GlobalKey();
  late final _reveal = AnimationController(vsync: this)
    ..addListener(_followHeader);
  _ChatPosition? _position;
  late final _turns = _reveal.drive(Tween<double>(begin: 0, end: -.25));
  double _origin = 0, _offsetPerUnit = 0;

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  String get _tool =>
      widget.entry.data['tool'] is String ? widget.entry.data['tool'] : '';
  bool get _invoice => _tool == 'invoices_search' || _args['kind'] == 'invoice';
  bool get _statistics => _tool == 'ledger_statistics';
  String get _statisticLabel {
    final group = switch (_args['group_by']) {
      'month' => '按月份',
      'day' => '按日期',
      'name' => _invoice ? '按销售方' : '按店铺',
      'meal' => '按餐次',
      'linked' => '按关联状态',
      _ => '',
    };
    if (group.isEmpty) return widget.entry.body;
    final type = _invoice ? '发票' : '订单';
    return widget.entry.body.replaceFirst('统计$type', '$type$group统计');
  }

  bool get _detail => _tool == 'get_record';
  bool get _duplicates => _tool == 'find_duplicates';
  String? get _duplicateSource => _duplicates && _result['source'] is String
      ? _result['source'] as String
      : null;

  String get _duplicateLabel {
    final file = _duplicateSource!;
    final name = file.characters;
    final display = !_expanded && name.length > 16
        ? '${name.take(7)}…${name.takeLast(8)}'
        : file;
    return widget.entry.body.replaceFirst('检查重复', '查重 $display');
  }

  bool get _attachments => _tool == 'list_attachments';
  bool get _shops => _tool == 'seller_history';
  bool get _memory => _tool == 'retrieve_memory';
  bool get _preferences => _tool == 'recall';
  ChatData _object(String key) {
    final value = widget.entry.data[key];
    return value is ChatData ? value : const {};
  }

  ChatData get _args => _object('args');
  ChatData get _result => _object('result');

  void _toggle() {
    _reveal.stop();
    setState(() => _expanded = !_expanded);
    updateKeepAlive();
    if (_expanded && _reveal.value == 0) {
      // Measure the body once while it is clipped to zero height.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded) _animate();
      });
    } else {
      _animate();
    }
  }

  void _animate() {
    final end = _expanded ? 1.0 : 0.0;
    if (_reveal.value == end) return;
    final scroll = Scrollable.maybeOf(context);
    _position = null;
    if (scroll != null &&
        scroll.axisDirection == AxisDirection.up &&
        scroll.position is _ChatPosition) {
      final pos = scroll.position as _ChatPosition;
      final viewport = scroll.context.findRenderObject() as RenderBox;
      final box = context.findRenderObject() as RenderBox;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final change = end - _reveal.value;
      final growth = _content.currentContext!.size!.height * change;
      // First use the space above the composer. Move the header up only
      // when needed, keeping it in view even for a group taller than the feed.
      final room =
          viewport.size.height - widget.bottomClearance - top - box.size.height;
      final lift = _expanded
          ? (growth - room).clamp(0.0, math.max(0.0, top - 12))
          : 0.0;
      final travel = math.max(pos.minScrollExtent - pos.pixels, growth - lift);
      _offsetPerUnit = travel / change;
      _origin = pos.pixels - _reveal.value * _offsetPerUnit;
      _position = pos;
    }
    _reveal
        .animateTo(
          end,
          duration: AppMotion.adaptive(context, AppMotion.emphasized),
          curve: Curves.easeInOut,
        )
        .then((_) {
          if (!mounted || _expanded || _reveal.value != 0) return;
          // Unmount the details only after the closing frame.
          setState(() {});
          updateKeepAlive();
        });
  }

  void _followHeader() {
    final position = _position;
    if (position == null) return;
    if (position.isScrollingNotifier.value) {
      _position = null;
      return;
    }
    // The first few frames of a short conversation may not scroll yet.
    // Use the absolute target so a temporarily clamped offset cannot drift.
    position.pendingPixels = _origin + _reveal.value * _offsetPerUnit;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final grouped = widget.entries.length > 1;
    final results = widget.entries
        .map((e) => e.data['result'])
        .whereType<ChatData>();
    final failed = results.any((r) => r['error'] != null);
    final review = results.any(
      (r) =>
          r['review_count'] is int && r['review_count'] > 0 ||
          r['image_issue'] != null ||
          r['failed'] is List && r['failed'].isNotEmpty == true,
    );
    final attention = (failed || review) && !(grouped && _expanded);
    final color = failed && !grouped
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final shops = _result['shops'];
    final label = grouped
        ? '执行了 ${widget.entries.length} 个查询操作${attention ? ' · 需核对' : ''}'
        : _shops && shops is List
        ? '查询历史关联 · ${shops.length} 家店'
        : _duplicateSource != null
        ? _duplicateLabel
        : _statistics
        ? _statisticLabel
        : !_memory && !HarnessTools.titles.containsKey(_tool)
        ? chatActionSummary(widget.entry)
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
                    attention
                        ? Icons.error_outline_rounded
                        : grouped
                        ? Icons.manage_search_rounded
                        : file || _attachments
                        ? Icons.description_outlined
                        : _memory
                        ? Icons.history_rounded
                        : _preferences
                        ? Icons.bookmark_border_rounded
                        : _tool == 'remember'
                        ? Icons.bookmark_added_outlined
                        : _tool == 'forget'
                        ? Icons.bookmark_remove_outlined
                        : !query
                        ? Icons.task_alt_rounded
                        : Icons.search_rounded,
                    size: 16,
                    color: attention
                        ? (failed
                              ? theme.colorScheme.error
                              : theme.colorScheme.tertiary)
                        : color,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: query && !_expanded ? 1 : null,
                      overflow: query && !_expanded
                          ? TextOverflow.ellipsis
                          : null,
                      style: theme.textTheme.bodyMedium?.copyWith(color: color),
                    ),
                  ),
                  if (query)
                    SizedBox(
                      width: 28,
                      child: Center(
                        child: RotationTransition(
                          turns: _turns,
                          child: HyperIcon(
                            Icons.chevron_left,
                            size: 12,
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
        if (_expanded || _reveal.value > 0)
          SizeTransition(
            sizeFactor: _reveal,
            alignment: Alignment.topCenter,
            child: IgnorePointer(
              key: _content,
              ignoring: !_expanded,
              child: grouped ? _groupBody() : _details(theme, file, color),
            ),
          ),
      ],
    );
  }

  Widget _groupBody() => Container(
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
  );

  Widget _details(ThemeData theme, bool file, Color color) {
    final filter = !file && (!_detail || (_args['offset'] ?? 0) > 0)
        ? _filters()
        : '';
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (filter.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(filter, style: theme.textTheme.bodyMedium),
                if (_result['total_cents'] case num total
                    when !_statistics && (_result['count'] ?? 0) > 1)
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
            _attachment(_result)
          else if (!_statistics ||
              _args['group_by'] != null ||
              _result['count'] == 0)
            ..._results(theme),
        ],
      ),
    );
  }

  String _filters() {
    final args = _args;
    if (_attachments) {
      return args['scope'] == 'available' ? '当前上下文的附件' : '最近一批附件';
    }
    if (_preferences) {
      return args['key'] != null ? '主题　${args['key']}' : '当前偏好';
    }
    if (_memory) {
      final start = (args['offset'] as int? ?? 0) + 1;
      return '已压缩的对话 · 从第 $start 条起';
    }
    if (_shops) {
      return args['seller'] is String ? '销售方　${args['seller']}' : '历史关联';
    }
    final type = _invoice ? '发票' : '订单';
    final start = args['start_date'], end = args['end_date'];
    final min = args['min_cents'], max = args['max_cents'];
    final filters = [
      if (_duplicates && args['date'] is String) chatDate(args['date']),
      if (_duplicates && args['amount_cents'] is num)
        chatAmount(args['amount_cents']),
      if (args['id'] case int id) '$type编号 #$id',
      if (args['name'] case String name) '${_invoice ? '销售方' : '商家'} $name',
      if (args['meal'] case String meal) chatMeal(meal),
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
    if (_duplicates && filters.isEmpty) {
      if (_duplicateSource == null) return '本轮附件与账本';
      return _result['count'] == 0 ? '核对范围 · 现有账本' : '';
    }
    return filters.isEmpty ? '全部$type' : filters.join(' · ');
  }

  Widget _statistic(ChatData row, {required bool sheet}) {
    final key = row['label'] as String? ?? '';
    final group = _args['group_by'];
    final label = switch (group) {
      'linked' => key == 'yes' ? '已关联' : '未关联',
      'meal' => chatMeal(key),
      'day' when key.isNotEmpty => chatDate(key),
      'month' when key.length == 7 && int.tryParse(key.substring(5)) != null =>
        '${key.substring(0, 4)}年${int.parse(key.substring(5))}月',
      _ => key.isEmpty ? '未填写' : key,
    };
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: sheet ? 8 : 0, vertical: 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '$label · ${row['count']} ${_invoice ? '张' : '笔'}',
            style: theme.textTheme.bodyMedium,
          ),
          Text(
            chatAmount(row['total_cents']),
            style: theme.textTheme.titleSmall,
          ),
        ],
      ),
    );
  }

  Widget _attachment(ChatData file) {
    final pdf = file['pdf'] == true;
    final text = (file['text'] as String? ?? '').trim().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    final status = switch (file['status']) {
      'unreadable' => '无法读取',
      'rewound' => '已回滚',
      'review' => '待核对',
      'duplicate' => '原件重复',
      'removed' => '单据已删除',
      'recorded' =>
        '已录入${file['kind'] == 'invoice' ? '发票' : '订单'} #${file['id']}${file['linked'] == true ? ' · 已关联' : ''}',
      'read' => '已读取',
      _ => null,
    };
    return ChatToolCard(
      icon: HyperIcon(
        pdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
        size: 18,
        color: Theme.of(context).colorScheme.primary,
      ),
      label: [
        if (file['image_attached'] == true) '已附图' else pdf ? 'PDF 文档' : '图片',
        ?status,
        if (_tool == 'read_attachment' && (_args['offset'] ?? 0) > 0)
          '从第 ${_args['offset'] + 1} 字起',
      ].join(' · '),
      name: file['name'],
      details: [
        if (file['issue'] case String issue) issue,
        if (file['image_issue'] case String issue) issue,
        if (file['reason'] case String reason)
          [if (file['source'] case String s) s, reason].join(' · '),
        if (text.isNotEmpty)
          text.length > 100 ? '${text.substring(0, 100)}…' : text
        else if (!_attachments && !_duplicates && file['issue'] == null)
          '未识别到文字',
        ...(file['warnings'] as List? ?? const []).whereType<String>(),
      ],
      onTap: file['file_id'] == null || file['status'] == 'unreadable'
          ? null
          : () => widget.onFile(file),
    );
  }

  Widget _card(ChatData row, [ValueChanged<String>? open]) {
    if (open == null &&
        _duplicateSource != null &&
        row['source'] == _duplicateSource) {
      row = {...row}..remove('source');
    }
    if (_duplicates && row['unchecked'] is String) {
      final theme = Theme.of(context);
      return Text(
        '未能核对 · ${row['unchecked']}',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    if (_statistics) return _statistic(row, sheet: open != null);
    if (_attachments || _duplicates && row['file_id'] != null) {
      return _attachment(row);
    }
    if (_memory || _preferences) {
      return ChatToolCard(
        icon: HyperIcon(
          _memory ? Icons.history_rounded : Icons.bookmark_border_rounded,
          size: 18,
          color: Theme.of(context).colorScheme.primary,
        ),
        label: row['label'],
        name: row['text'],
      );
    }
    if (!_shops) {
      return ChatReceiptCard(
        record: row,
        invoice: row['kind'] == null ? _invoice : row['kind'] == 'invoice',
        open: open,
      );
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
    final rows = <ChatData>[
      if (_duplicates)
        for (final name
            in (_result['failed'] as List? ?? const []).whereType<String>())
          {'unchecked': name},
      ...(_result[_shops ? 'shops' : 'records'] as List? ?? const [])
          .cast<ChatData>(),
    ];
    final count =
        _result[_statistics ? 'group_count' : 'count'] as int? ?? rows.length;
    final paged =
        widget.entry.data['pages'] == true ||
        !_shops && (count > rows.length || _result['next_offset'] != null);
    return [
      if (rows.isEmpty && !_duplicates)
        Text(
          count > 0
              ? '本页没有记录'
              : _attachments
              ? '没有可用的附件'
              : _memory
              ? '没有更多聊天记录'
              : _preferences
              ? '暂无匹配的偏好'
              : _shops
              ? '暂无历史关联'
              : '未查到匹配的${_invoice ? '发票' : '订单'}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      for (final row in _preview(rows)) _card(row),
      if (rows.length > 2 || paged && widget.onAllResults != null)
        HyperAction(
          tone: HyperTone.text,
          onPressed: _reading ? null : () => _showAll(rows, paged),
          child: Text(_reading ? '读取中…' : '查看全部'),
        ),
    ];
  }

  Iterable<ChatData> _preview(List<ChatData> rows) {
    if (!_attachments || rows.length <= 2) return rows.take(2);
    bool needsReview(ChatData r) =>
        r['status'] == 'review' || r['status'] == 'unreadable';
    return rows
        .where(needsReview)
        .followedBy(rows.where((r) => !needsReview(r)))
        .take(2);
  }

  Future<void> _showAll(List<ChatData> rows, bool paged) async {
    // Fully saved results remain a snapshot. Only incomplete pages need a
    // fresh read, since orders can have changed since the conversation.
    final snapshot = widget.entry.data['pages'] == true;
    final current = paged && !snapshot && widget.onAllResults != null;
    if ((current || snapshot) && widget.onAllResults != null) {
      setState(() => _reading = true);
      try {
        final result = await widget.onAllResults!(widget.entry);
        rows = [
          if (_duplicates)
            for (final name
                in (result['failed'] as List? ?? const []).whereType<String>())
              {'unchecked': name},
          ...(result['records'] as List).cast<ChatData>(),
        ];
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
    final type = _attachments
        ? '附件'
        : _duplicates
        ? '查重结果'
        : _statistics
        ? (_invoice ? '发票统计' : '订单统计')
        : _detail
        ? '单据详情'
        : _memory
        ? '聊天记录'
        : _preferences
        ? '偏好'
        : _shops
        ? '历史关联'
        : _invoice
        ? '发票'
        : '订单';
    final unit = _attachments
        ? '份'
        : _duplicates
        ? '条'
        : _statistics
        ? '组'
        : _memory || _preferences || _detail
        ? '条'
        : _shops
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
