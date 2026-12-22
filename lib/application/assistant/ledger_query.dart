part of 'harness_tools.dart';

const _groupBy = {
  'type': 'string',
  'enum': ['day', 'month', 'name', 'meal', 'linked'],
};

/// One filter and money projection for chat searches, detail and totals.
/// The model only selects named dimensions. All filter values stay bound.
class _LedgerQuery {
  _LedgerQuery(this.invoice, this.args, this.all);
  final bool invoice, all;
  final ChatData args;

  String get _table => invoice ? 'invoices' : 'orders';
  String get _name => invoice ? 'seller_name' : 'shop_name';
  String get _number => invoice ? 'invoice_number' : 'order_number';
  String get _day => invoice ? 'invoice_date' : 'order_date';
  String get _owner => invoice ? 'invoice_id' : 'order_id';
  String get _related => invoice ? 'order_id' : 'invoice_id';
  String get _amount => invoice ? 'total_amount' : 'amount';
  String get _cents => 'CAST(round(t.$_amount*100) AS INTEGER)';
  String get _linkedSql =>
      'EXISTS (SELECT 1 FROM invoice_order_relations l WHERE l.$_owner=t.id)';
  String get kind => invoice ? 'invoice' : 'order';
  int get _offset => all ? 0 : args['offset'] as int? ?? 0;
  String get _page => all ? '' : 'LIMIT 20 OFFSET ?';
  List<Object?> get _pageArgs => [if (!all) _offset];

  (String, List<Object?>) _filter() {
    if (invoice && (args['meal'] != null || args['group_by'] == 'meal')) {
      throw const FormatException('请按订单查询餐次');
    }
    final clauses = <String>[], values = <Object?>[];
    for (final (key, sql) in [
      ('id', 't.id=?'),
      ('number', 't.$_number=?'),
      ('name', 'instr(t.$_name,?)>0'),
      ('meal', 't.meal_time=?'),
      ('min_cents', '$_cents>=?'),
      ('max_cents', '$_cents<=?'),
    ]) {
      if (args[key] != null) {
        clauses.add(sql);
        values.add(args[key]);
      }
    }
    final start = args['start_date'] == null
        ? null
        : HarnessTools._date(args['start_date']);
    final end = args['end_date'] == null
        ? null
        : HarnessTools._date(args['end_date']);
    if (start != null && end != null && start.isAfter(end)) {
      throw const FormatException('开始日期不能晚于结束日期');
    }
    if (start != null) {
      clauses.add('t.$_day>=?');
      values.add(DateFormatter.formatStorage(start));
    }
    // Historical rows may include a time after YYYY-MM-DD.
    if (end != null) {
      clauses.add('t.$_day<?');
      values.add(
        DateFormatter.formatStorage(DateTime(end.year, end.month, end.day + 1)),
      );
    }
    if (args['linked'] != null) {
      clauses.add("${args['linked'] == 'no' ? 'NOT ' : ''}$_linkedSql");
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    return (where, values);
  }

  // Manual edits invalidate the assistant's previous fee split.
  static const _basis = '''
    LEFT JOIN assistant_order_basis b ON b.order_id=t.id
      AND b.manual=COALESCE((SELECT manual FROM assistant_versions
                             WHERE ref='o'||t.id),0)''';

  Future<List<ChatData>> _rows(
    DatabaseExecutor tx,
    String where,
    List<Object?> values, {
    bool detail = false,
  }) async {
    final rows = await tx.rawQuery(
      '''
      SELECT t.id,t.$_name AS name,t.$_number AS number,t.$_day AS date,
        $_cents AS amount_cents,
        ${invoice ? '' : 't.meal_time AS meal,b.delivery AS delivery_cents,b.billable AS billable_cents,'}
        ${detail ? "t.created_at,t.updated_at,CASE WHEN COALESCE(t.image_path,'')='' THEN NULL WHEN lower(t.image_path) LIKE '%.pdf' THEN 'pdf' ELSE 'image' END AS original," : ''}
        (SELECT group_concat(l.$_related) FROM invoice_order_relations l
          WHERE l.$_owner=t.id) AS related_ids
      FROM $_table t ${invoice ? '' : _basis}
      $where ORDER BY t.$_day DESC,t.id DESC $_page''',
      [...values, ..._pageArgs],
    );
    return [
      for (final row in rows)
        {
          ...row,
          'kind': kind,
          'related_ids': [
            for (final id in (row['related_ids'] as String? ?? '').split(','))
              if (id.isNotEmpty) int.parse(id),
          ],
        },
    ];
  }

  Future<ChatData> search(Database db, {bool statistics = false}) async {
    final (where, values) = _filter();
    final sql = 'FROM $_table t $where';
    final group = statistics ? args['group_by'] : null;
    final key = switch (group) {
      'day' => "substr(t.$_day,1,10)",
      'month' => "substr(t.$_day,1,7)",
      'name' => 'trim(t.$_name)',
      'meal' => 't.meal_time',
      'linked' => "CASE WHEN $_linkedSql THEN 'yes' ELSE 'no' END",
      null => null,
      _ => throw const FormatException('暂不支持该统计方式'),
    };
    const count = 'COUNT(*) AS count';
    final sum = 'COALESCE(SUM($_cents),0) AS total_cents';
    return db.transaction((tx) async {
      final totals = (await tx.rawQuery(
        "SELECT $count,$sum ${key == null ? '' : ",COUNT(DISTINCT COALESCE($key,'')) AS group_count"} $sql",
        values,
      )).single;
      final rows = statistics
          ? key == null
                ? <ChatData>[]
                : await tx.rawQuery(
                    "SELECT COALESCE($key,'') AS label,$count,$sum $sql GROUP BY label "
                    "ORDER BY ${group == 'month' || group == 'day' ? 'label DESC' : 'total_cents DESC,label'} $_page",
                    [...values, ..._pageArgs],
                  )
          : await _rows(tx, where, values);
      final total = statistics ? totals['group_count'] ?? 0 : totals['count'];
      return {
        ...totals,
        'kind': kind,
        if (statistics) 'group_by': group,
        'records': rows,
        if (_offset + rows.length < (total as int))
          'next_offset': _offset + rows.length,
      };
    });
  }

  /// The root and both sides of its links come from the same SQLite snapshot.
  /// An offset applies to linked records only, never to the root.
  Future<ChatData> detail(Database db) => db.transaction((tx) async {
    final id = args['id'] as int;
    final root = await _LedgerQuery(
      invoice,
      const {},
      true,
    )._rows(tx, 'WHERE t.id=?', [id], detail: true);
    if (root.isEmpty) return {'kind': kind, 'records': [], 'count': 0};
    final sourceId = await ChatHistory.sourceFile(tx, invoice, id);
    if (sourceId != null) root.single['file_id'] = sourceId;
    final count = (root.single['related_ids'] as List).length;
    final related = _LedgerQuery(!invoice, args, all);
    final linked = count == 0
        ? <ChatData>[]
        : await related._rows(
            tx,
            'WHERE t.id IN (SELECT $_related FROM invoice_order_relations WHERE $_owner=?)',
            [id],
          );
    return {
      'kind': kind,
      'count': count + 1,
      'records': [root.single, ...linked],
      if (_offset + linked.length < count)
        'next_offset': _offset + linked.length,
    };
  });
}
