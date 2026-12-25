part of 'harness_tools.dart';

extension _AttachmentQueries on HarnessTools {
  Future<ChatData> _readAttachment(ChatData args) async {
    final file = await _file(args);
    final info = file.info;
    if (info['unreadable'] == true) {
      throw const FormatException('原件无法读取，请重新选择');
    }
    const changed = FormatException('原件缺失或已变化，请重新选择');
    try {
      if (await intakeDigest(file.path) != info['hash']) throw changed;
    } on FileSystemException {
      throw changed;
    }
    final offset = args['offset'] as int? ?? 0;
    const page = 6000;
    var text = info['text'] as String? ?? '';
    var truncated = info['text_truncated'] == true;
    if (truncated && offset + page > text.length) {
      final draft = await (reader ?? IntakeReader()).read(
        AssistantAttachment(file.path),
      );
      if (draft.hash != info['hash'] || draft.originalReadable == false) {
        throw changed;
      }
      history.checkContent?.call(draft.evidence);
      if (draft.evidence.isEmpty) throw const FormatException('文字提取失败，请核对原件');
      text = draft.evidence;
      truncated = false;
    }
    if (offset > text.length) throw const FormatException('已超出附件文字范围');
    final end = (offset + page).clamp(0, text.length);
    final result = {...info, 'text': text.substring(offset, end)}
      ..remove('hash')
      ..remove('text_truncated');
    if (truncated || end < text.length) result['next_offset'] = end;
    if (args['image'] == true && images != null) {
      final issue = info['pdf'] == true
          ? 'PDF 仅读取文字'
          : await images!.add(info['file_id'], file.path);
      if (issue == null) {
        result['image_attached'] = true;
        if (result['error'] != null) result['issue'] = result.remove('error');
      } else {
        result['image_issue'] = issue;
      }
    }
    return result;
  }

  Future<ChatData> _duplicates(ChatData args) async {
    final fileId = args['file_id'];
    final byFields = _common.keys.any(args.containsKey);
    if (fileId == null &&
        byFields &&
        (args['kind'] == null ||
            (args['number'] == null &&
                (args['name'] == null ||
                    args['date'] == null ||
                    args['amount_cents'] == null)))) {
      throw const FormatException('请提供单据类型和单号，或同时提供名称、日期和金额');
    }
    final candidates = <AssistantFile?>[
      if (fileId != null)
        await _file(args)
      else if (byFields)
        null
      else
        for (final file in _incoming) file,
    ];
    if (candidates.isEmpty) {
      throw const FormatException('本轮没有附件，请指定文件或单号');
    }

    final drafts = <IntakeDraft>[];
    for (final file in candidates) {
      final info = file?.info ?? const <String, dynamic>{};
      final hints = <String, dynamic>{...?info['hints'] as ChatData?, ...args};
      drafts.add(
        IntakeDraft(
          path: file?.path ?? '',
          hash: info['hash'] ?? '',
          isInvoice: hints['kind'] == null
              ? info['pdf'] == true
              : hints['kind'] == 'invoice',
          number: hints['number'] ?? '',
          name: hints['name'] ?? '',
          amountCents: hints['amount_cents'],
          date: hints['date'] == null
              ? null
              : HarnessTools._date(hints['date']),
        ),
      );
    }
    final (orders, invoices) = await history.run(
      (db) => db.transaction(
        (tx) async => (
          (await tx.query('orders')).map(Order.fromJson).toList(),
          (await tx.query('invoices')).map(Invoice.fromJson).toList(),
        ),
      ),
    );
    final preview = IntakeDuplicates();
    final checked = byFields && fileId == null
        ? [
            drafts.single.copyWith(
              checked: true,
              duplicates: await preview.ledgerMatches(
                drafts.single,
                orders: orders,
                invoices: invoices,
              ),
            ),
          ]
        : await preview.check(
            drafts,
            orders: orders,
            invoices: invoices,
            stopped: cancelled,
          );
    if (cancelled()) throw const JournalConflict('已停止');
    final records = <ChatData>[];
    final matched = <String>{};
    final failed = <String>[];
    final ledger = {
      for (final o in orders)
        (false, o.id): <String, dynamic>{
          'id': o.id,
          'name': o.shopName,
          'number': o.orderNumber,
          'amount_cents': (o.amount * 100).round(),
          'date': o.orderDate,
          'meal': o.mealTime,
        },
      for (final i in invoices)
        (true, i.id): <String, dynamic>{
          'id': i.id,
          'name': i.sellerName,
          'number': i.invoiceNumber,
          'amount_cents': (i.totalAmount * 100).round(),
          'date': i.invoiceDate,
        },
    };
    for (final (index, item) in checked.indexed) {
      final info = candidates[index]?.info;
      if (!item.checked || info?['unreadable'] == true) {
        failed.add(info?['name'] ?? '附件');
        continue;
      }
      for (final duplicate in item.duplicates) {
        final other = duplicate.batchIndex;
        if (other != null && other > index) continue;
        final target = other == null ? null : candidates[other]?.info;
        if (target?['unreadable'] == true) continue;
        if (info != null) matched.add(info['file_id']);
        records.add({
          'kind': duplicate.isInvoice ? 'invoice' : 'order',
          'reason': duplicate.reason,
          'rule': duplicate.rule.name,
          if (info != null) ...{
            'source': info['name'],
            'source_file_id': info['file_id'],
          },
          if (target == null)
            ...?ledger[(duplicate.isInvoice, duplicate.ledgerId)]
          else ...{
            'name': target['name'],
            'pdf': target['pdf'],
            'ext': target['ext'],
            'file_id': target['file_id'],
          },
        });
      }
    }
    return {
      'checked': checked.length - failed.length,
      'count': records.length,
      'records': records,
      'matched_files': matched.length,
      if (fileId != null) 'source': candidates.single!.info['name'],
      if (failed.isNotEmpty) 'failed': failed,
    };
  }

  /// Store the lightweight snapshot for local expansion. The model receives
  /// just its requested page. Expanding a result cannot trigger a new scan.
  ChatData _page(ChatData result, ChatData args) {
    final rows = result['records'] as List;
    final offset = args['offset'] as int? ?? 0;
    final page = rows.skip(offset).take(20).toList();
    return {
      ...result,
      'records': page,
      if (offset + page.length < rows.length)
        'next_offset': offset + page.length,
    };
  }
}
