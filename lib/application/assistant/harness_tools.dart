import 'dart:convert';
import 'dart:io';
import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../core/services/log_config.dart';
import '../../core/services/log_service.dart';
import '../../core/utils/date_formatter.dart';
import '../../data/models/invoice.dart';
import '../../data/models/order.dart';
import 'assistant_attachment.dart';
import 'intake.dart';
import 'intake_duplicates.dart';
import 'intake_parser.dart';
import 'intake_reader.dart';
import 'journal.dart';
import 'request_images.dart';

part 'native_actions.dart';
part 'ledger_query.dart';
part 'attachment_queries.dart';

typedef AssistantFile = ({String path, ChatData info});
typedef ToolRun = Future<ChatData> Function(ChatData);
const _text = {'type': 'string'};
const _positive = {'type': 'integer', 'minimum': 1};
const _money = {'type': 'integer', 'minimum': 0, 'maximum': 999999999};
const _kind = {
  'type': 'string',
  'enum': ['order', 'invoice'],
};
const _meal = {
  'type': 'string',
  'enum': ['breakfast', 'lunch', 'dinner'],
};
const _linked = {
  'type': 'string',
  'enum': ['yes', 'no'],
};
const _common = {
  'name': _text,
  'date': _text,
  'amount_cents': _positive,
  'number': _text,
};
const _search = {
  'id': _positive,
  'name': _text,
  'number': _text,
  'start_date': _text,
  'end_date': _text,
  'min_cents': _money,
  'max_cents': _money,
  'offset': _money,
  'linked': _linked,
};
const _links = {
  'invoice_id': _positive,
  'order_ids': {
    'type': 'array',
    'items': _positive,
    'minItems': 1,
    'uniqueItems': true,
  },
};

class HarnessTools {
  HarnessTools(
    this.history,
    this.turn,
    this.files,
    this.cancelled,
    this.progress,
    this.onEntry, {
    this._logSink = defaultServiceLogSink,
    this.images,
    this.reader,
    this.ledgerView,
  }) : _incoming = files.values.toList(growable: false);
  final ServiceLogSink _logSink;
  final RequestImages? images;
  final IntakeReader? reader;
  final ChatLedgerView? ledgerView;
  final ChatHistory history;
  final int turn;
  final Map<String, AssistantFile> files;
  final List<AssistantFile> _incoming;
  final bool Function() cancelled;
  final void Function(String?) progress;
  final void Function(ChatEntry) onEntry;

  static const titles = {
    'orders_search': '查询订单',
    'invoices_search': '查询发票',
    'get_record': '查看单据',
    'find_duplicates': '检查重复',
    'list_attachments': '查询附件',
    'ledger_statistics': '统计账目',
    'seller_history': '查找销售方对应的店铺',
    'read_attachment': '读取附件',
    'add_order': '添加订单',
    'add_invoice': '添加发票',
    'edit_record': '修改单据',
    'link_orders': '关联订单',
    'unlink_orders': '解除关联',
    'show_widget': '展示结果',
    'remember': '记住偏好',
    'recall': '查询偏好',
    'forget': '忘记偏好',
  };

  List<core.Tool> get tools => [
    for (final bill in [false, true])
      _tool(
        bill ? 'invoices_search' : 'orders_search',
        '查${bill ? '发票' : '订单'}及关联 ID，按名称包含、单号、日期范围（含首尾）、关联状态或金额筛选，返回全部命中合计与 20 条记录。offset 翻页。',
        {..._search, if (!bill) 'meal': _meal},
        [],
      ),
    _tool(
      'get_record',
      '按 kind 和 id 取单据详情、原件类型、可用的聊天文件 ID 及关联单据明细。records 第一条为本单，之后为关联单据，offset 仅用于关联单据翻页。',
      {'kind': _kind, 'id': _positive, 'offset': _money},
      ['kind', 'id'],
    ),
    _tool(
      'ledger_statistics',
      '在账本按分汇总全部符合条件的订单实付或发票票面金额。可按日期、月份、名称、餐次（仅订单）或关联状态分组。筛选同查询，offset 每页 20 组。求合计和分组优先用此工具。',
      {'kind': _kind, ..._search, 'meal': _meal, 'group_by': _groupBy},
      ['kind'],
    ),
    _tool(
      'seller_history',
      '按发票销售方查历史关联的店铺、票数、订单数和实付，辅助判断单开和合开。',
      {'seller': _text},
      ['seller'],
    ),
    _tool(
      'find_duplicates',
      '只查重，不写入。空参数一次核对本轮全部附件和账本。指定 file_id 只核对一份，可补充识别字段。无附件时可指定 kind 和单号，或 kind、名称、日期、金额。返回同一原件、同号和疑似重复证据，疑似项须核实。offset 翻页。',
      {'file_id': _text, 'kind': _kind, ..._common, 'offset': _money},
      [],
    ),
    _tool(
      'list_attachments',
      '列出最近一批聊天附件的文件 ID 和处理状态。scope=available 含本次清除上下文之后所有批次，最新在前。offset 每页 20 份。',
      {
        'scope': {
          'type': 'string',
          'enum': ['latest', 'available'],
        },
        'offset': _money,
      },
      [],
    ),
    _tool(
      'read_attachment',
      '按文件 ID 读取识别线索和文字。长文本按 next_offset 继续读取。${images == null ? '' : '如需看图，image=true 在下一次请求附上图片，单步最多 ${RequestImages.maxCount} 张。PDF 仅读文字。'}',
      {
        'file_id': _text,
        'offset': _money,
        if (images != null) 'image': {'type': 'boolean'},
      },
      ['file_id'],
    ),
    for (final bill in [false, true])
      _tool(
        bill ? 'add_invoice' : 'add_order',
        '用附件新增${bill ? '发票，name 为销售方，金额为价税合计，支持图片或 PDF' : '图片订单，name 为店铺，金额为实际支付。可选填写明确的实付配送费和可开票金额'}，返回真实 ID。金额均为分。',
        {
          'file_id': _text,
          ..._common,
          if (!bill) ...{
            'meal': _meal,
            'delivery_cents': _money,
            'billable_cents': _positive,
          },
        },
        ['file_id', 'name', 'date', 'amount_cents', if (!bill) 'meal'],
      ),
    _tool(
      'edit_record',
      '修改已有订单或发票，传数据库 ID 和要改的字段，meal 仅用于订单。',
      {'kind': _kind, 'id': _positive, ..._common, 'meal': _meal},
      ['kind', 'id'],
    ),
    _tool(
      'link_orders',
      '把一个或多个订单关联到同一张发票，传数据库 ID。',
      _links,
      _links.keys.toList(),
    ),
    _tool('unlink_orders', '解除指定发票和所列订单的关联。', _links, _links.keys.toList()),
    _tool(
      'remember',
      '仅在本轮用户明确要求长期记住或更正时保存一条稳定偏好。key 是简短中文主题，更正时沿用原主题，value 是具体偏好，尽量沿用用户原话。禁止保存从单据或历史关联推断的规则。',
      {
        'key': {..._text, 'maxLength': 40},
        'value': {..._text, 'maxLength': 200},
      },
      ['key', 'value'],
    ),
    _tool('recall', '查询现行长期偏好。可指定 key 筛选主题。', {'key': _text}, []),
    _tool(
      'forget',
      '仅在用户本轮明确要求忘记某个偏好时删除，使用现有主题 key。歧义时先询问。',
      {'key': _text},
      ['key'],
    ),
    _tool(
      'show_widget',
      '将比较、重点或统计作为 ChatKit 组件显示。widget 为 JSON 字符串，根节点 Card 或 ListView，children 数组。列表子项 ListViewItem。内容节点 Title、Text、Caption 用 value 字符串，支持 Row、Col、Divider。无需重复朗读。',
      {'widget': _text},
      ['widget'],
    ),
  ];

  core.Tool _tool(
    String name,
    String description,
    ChatData properties,
    List<String> required,
  ) => core.Tool(
    parameterMode: core.ToolParameterMode.object,
    name: name,
    description: description,
    parameters: {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    },
    executable: (Map<String, dynamic> args) => execute(name, args),
  );

  // Logs may be exported. Only expose bounded filters, never free-form
  // strings, document identifiers, amounts, attachment data or widget JSON.
  static final _logDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static const _enums = {'kind': _kind, 'meal': _meal, 'linked': _linked};
  static Map<String, Object> _logArgs(ChatData args) {
    final safe = <String, Object>{};
    for (final MapEntry(:key, :value) in args.entries) {
      switch (key) {
        case 'start_date' || 'end_date' || 'date':
          safe[key] = value is String && _logDate.hasMatch(value)
              ? value
              : '***';
        case 'kind' || 'meal' || 'linked':
          final choices = _enums[key]!['enum'] as List;
          safe[key] = choices.contains(value) ? value : '***';
        case 'offset' when value is int:
          safe[key] = value;
        case 'order_ids' when value is List:
          safe['order_count'] = value.length;
        default:
          safe[key] = '***';
      }
    }
    return safe;
  }

  Future<ChatData> execute(String tool, ChatData args) async {
    if (cancelled()) throw const JournalConflict('已停止');
    history.checkContent?.call(args);
    final title = titles[tool]!;
    _logSink(
      'I',
      LogConfig.moduleLlm,
      '助手调用 $tool，参数 ${jsonEncode(_logArgs(args))}',
    );
    progress(title);
    final ChatEntry entry;
    try {
      entry = await _dispatch(tool, args, title);
    } on Object catch (e) {
      if (cancelled()) rethrow;
      final error = e is JournalConflict
          ? e.message
          : e is FormatException
          ? e.message
          : '执行失败，请核对单据和参数';
      final result = {'error': error};
      final failed = await history.append('tool', '$title · $error', {
        'tool': tool,
        if (preferenceTools.contains(tool)) 'source': turn,
        'args': args,
        'result': result,
      });
      onEntry(failed);
      return result;
    } finally {
      progress(null);
    }
    onEntry(entry);
    final result = entry.data['result'] as ChatData;
    if (entry.data['pages'] == true) return result;
    return tool == 'list_attachments' || tool == 'find_duplicates'
        ? _page(result, args)
        : result;
  }

  Future<ChatEntry> _dispatch(String tool, ChatData args, String title) async {
    ChatData result;
    switch (tool) {
      case 'remember':
      case 'recall':
      case 'forget':
        return history.preference(tool, args, turn, cancelled);
      case 'add_order':
      case 'add_invoice':
        final bill = tool == 'add_invoice';
        final file = await _file(args), info = file.info;
        if (info['unreadable'] == true || info['hash'] == '') {
          throw const FormatException('原件无法读取，请重新选择');
        }
        var multiple = info['multiple'] as bool?;
        if (multiple == null) {
          // Older attachments could lack page boundaries, or have only a
          // clipped text preview. Recheck the original before any write.
          final draft = await (reader ?? IntakeReader()).read(
            AssistantAttachment(file.path),
          );
          if (draft.hash != info['hash'] || draft.originalReadable == false) {
            throw const FormatException('原件无法读取或已变化，请重新选择');
          }
          multiple = draft.multiple;
        }
        if (multiple) {
          throw const FormatException('原件可能包含多张单据，请拆分后发送或手动核对录入');
        }
        if (!bill && info['pdf'] == true) {
          throw const FormatException('订单需要图片原件');
        }
        final cents = args['amount_cents'] as int;
        final delivery = args['delivery_cents'] as int?,
            billable = args['billable_cents'] as int?;
        if (delivery != null && delivery >= cents ||
            billable != null &&
                (billable > cents ||
                    delivery != null && billable + delivery != cents)) {
          throw const FormatException('配送费与可开票金额不一致');
        }
        final draft = IntakeDraft(
          path: file.path,
          isInvoice: bill,
          name: args['name'],
          number: args['number'] ?? '',
          date: _date(args['date']),
          amountCents: cents,
          deliveryCents: delivery,
          billableCents: billable,
          mealType: bill ? null : MealTime.values.byName(args['meal']),
          checked: true,
          hash: info['hash'],
          source: '助手',
        );
        return history.create(draft, tool, args, turn, cancelled);
      case 'link_orders':
      case 'unlink_orders':
        return history.relate(
          args,
          turn,
          cancelled,
          unlink: tool == 'unlink_orders',
          ledgerView: ledgerView,
        );
      case 'edit_record':
        final bill = args['kind'] == 'invoice';
        if (bill && args.containsKey('meal')) {
          throw const FormatException('发票没有餐次');
        }
        return history.edit(
          args,
          {
            if (args['name'] != null)
              (bill ? 'seller_name' : 'shop_name'): args['name'],
            if (args['amount_cents'] != null)
              (bill ? 'total_amount' : 'amount'): args['amount_cents'] / 100,
            if (args['date'] != null)
              (bill ? 'invoice_date' : 'order_date'):
                  DateFormatter.formatStorage(_date(args['date'])),
            if (args['number'] != null)
              (bill ? 'invoice_number' : 'order_number'): args['number'],
            if (args['meal'] != null) 'meal_time': args['meal'],
          },
          turn,
          cancelled,
          ledgerView: ledgerView,
        );
      case 'orders_search':
      case 'invoices_search':
      case 'ledger_statistics':
      case 'get_record':
        result = await history.run((db) => query(db, tool, args));
        final bill = result['kind'] == 'invoice';
        final type = bill ? '发票' : '订单';
        final count = '${result['count']} ${bill ? '张' : '笔'}';
        title = switch (tool) {
          'get_record' =>
            '查看$type #${args['id']}${result['count'] == 0 ? ' · 未找到' : ''}',
          'ledger_statistics' =>
            '统计$type · $count · ¥${(result['total_cents'] / 100).toStringAsFixed(2)}',
          _ => '$title · 共 $count',
        };
      case 'list_attachments':
        final all = args['scope'] == 'available';
        final rows = await history.attachmentIndex(all: all, turn: turn);
        final counts = <String, int>{};
        for (final row in rows) {
          counts.update(row['status'], (n) => n + 1, ifAbsent: () => 1);
        }
        final review = (counts['review'] ?? 0) + (counts['unreadable'] ?? 0);
        result = {
          'count': rows.length,
          'records': rows,
          'counts': counts,
          'linked': rows.where((r) => r['linked'] == true).length,
          if (review > 0) 'review_count': review,
        };
        title = '查询附件 · ${rows.length} 份${review > 0 ? ' · $review 份待核对' : ''}';
      case 'find_duplicates':
        result = await _duplicates(args);
        final failed = (result['failed'] as List?)?.length ?? 0;
        title = [
          '检查重复',
          if (result['checked'] > 0)
            result['count'] == 0 ? '未发现重复' : '${result['count']} 个匹配',
          if (failed > 0) '$failed 份未核对',
        ].join(' · ');
      case 'read_attachment':
        result = await _readAttachment(args);
        title = '读取 ${result['name']}';
      case 'seller_history':
        final rows = await history.run(
          (db) => db.rawQuery(
            """
       SELECT o.shop_name, COUNT(DISTINCT i.id) AS invoice_count,COUNT(*) AS order_count,
          SUM(CAST(ROUND(o.amount*100) AS INTEGER)) AS paid_cents,MAX(i.invoice_date) AS latest
       FROM invoices i JOIN invoice_order_relations l ON i.id=l.invoice_id JOIN orders o ON l.order_id=o.id
       WHERE trim(i.seller_name)=? GROUP BY o.shop_name ORDER BY invoice_count DESC""",
            [args['seller'].trim()],
          ),
        );
        result = {'shops': rows};
        title = '${args['seller']} · 历史关联 ${rows.length} 家店';
      case 'show_widget':
        Object? node;
        try {
          node = jsonDecode(args['widget']);
        } on FormatException {
          throw const FormatException('组件 JSON 格式无效');
        }
        if (!validChatWidget(node)) {
          throw const FormatException('请提供包含有效 children 的 Card 或 ListView');
        }
        result = {'displayed': true};
      default:
        throw const FormatException('工具不存在');
    }
    if (cancelled()) throw const JournalConflict('已停止');
    return history.append('tool', title, {
      'tool': tool,
      'args': args,
      'result': result,
    });
  }

  Future<AssistantFile> _file(ChatData args) async {
    final id = args['file_id'] as String;
    final current = files[id];
    if (current != null) return current;
    final info = await history.attachment(id);
    if (info == null) throw const FormatException('找不到附件，请重新选择');
    final folder = await history.attachmentFolder();
    return files[id] = (
      path: p.join(folder.path, '$id${info['ext']}'),
      info: info,
    );
  }

  static DateTime _date(String text) =>
      IntakeParser.date(text) ??
      (throw const FormatException('日期请使用 YYYY-MM-DD'));

  /// Only local result sheets can opt out of the model's page size.
  static Future<ChatData> query(
    Database db,
    String tool,
    ChatData args, {
    bool all = false,
  }) {
    final invoice = tool == 'invoices_search' || args['kind'] == 'invoice';
    final query = _LedgerQuery(invoice, args, all);
    return switch (tool) {
      'orders_search' || 'invoices_search' => query.search(db),
      'get_record' => query.detail(db),
      'ledger_statistics' => query.search(db, statistics: true),
      _ => throw ArgumentError('查询类型无效'),
    };
  }
}

/// Small, native subset of OpenAI ChatKit's widget wire format.
bool validChatWidget(Object? node, {int depth = 0, String? parent}) {
  if (depth > 7 || node is! ChatData) return false;
  final type = node['type'];
  if (depth == 0 && type != 'Card' && type != 'ListView') return false;
  if ((parent == 'ListView') != (type == 'ListViewItem')) return false;
  if (const {'Title', 'Caption', 'Text'}.contains(type)) {
    return node['value'] is String;
  }
  if (type == 'Divider') return true;
  if (!const {
    'Card',
    'ListView',
    'ListViewItem',
    'Row',
    'Col',
  }.contains(type)) {
    return false;
  }
  final children = node['children'];
  return children is List &&
      children.isNotEmpty &&
      children.length <= 40 &&
      children.every(
        (child) => validChatWidget(child, depth: depth + 1, parent: type),
      );
}
