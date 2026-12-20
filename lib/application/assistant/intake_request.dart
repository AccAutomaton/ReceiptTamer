import 'ledger_reader.dart';

/// Interpret the same instruction in the composer and in the review desk.
/// Automatic saving requires its own, stricter allowlist.
class IntakeRequest {
  const IntakeRequest(this.text);

  final String text;

  static final _invoices = RegExp('(?:只|先|仅)(?:存票|保存发票)');
  static final _duplicates = RegExp('(?:只|仅)(?:查重|检查重复)');
  static final _preview = RegExp('只看|预览|先看|别保存|不要保存|不入库|先不存|只识别|仅识别|不要入库|不保存');
  static final _review = RegExp(
    '核对剩余订单|查重|检查重复|识别|入库|保存|存票|配对|匹配|整理附件|(?:^|[^未已待])关联订单',
  );

  bool get onlyInvoices => _invoices.hasMatch(text);
  bool get duplicatesOnly => _duplicates.hasMatch(text);
  bool get previewOnly => duplicatesOnly || _preview.hasMatch(text);

  // A query like “本月未关联订单” or “第一张关联订单” must not
  // consume the pending attachments or create a new batch.
  bool get processesFiles =>
      text.trim().isEmpty ||
      ((previewOnly || onlyInvoices || _review.hasMatch(text)) &&
          !LedgerReader.recognizes(text));
}
