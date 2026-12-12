import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';

import 'intake.dart';

/// Strict parsing is shared by local extraction and the correction form.
/// A missing timestamp must not turn an unknown meal into breakfast.
class IntakeParser {
  const IntakeParser();

  static int? cents(String value) {
    final money = RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$');
    if (!money.hasMatch(value.trim())) return null;
    final parts = value.trim().replaceAll(',', '').split('.');
    final whole = int.tryParse(parts.first);
    if (whole == null || whole > 90071992547409) return null;
    return whole * 100 +
        (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  }

  static const _stamp =
      r'(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?(?:[\sT]*(\d{1,2})[：:](\d{2})(?:[：:](\d{2}))?)?';

  static DateTime? date(String value) {
    final m = RegExp('^$_stamp\$').firstMatch(value.trim());
    if (m == null) return null;
    int n(int index) => int.parse(m[index] ?? '0');
    final parsed = DateTime(n(1), n(2), n(3), n(4), n(5), n(6));
    final actual = [
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
    ];
    for (var i = 0; i < actual.length; i++) {
      if (actual[i] != n(i + 1)) return null;
    }
    return parsed.year > 0 ? parsed : null;
  }

  IntakeDraft parse({
    required String path,
    required String hash,
    required String text,
    bool pdf = false,
    bool multiPage = false,
    String? source,
  }) {
    final content = text
        .replaceAll(RegExp(r'[\t 　]+'), ' ')
        .replaceAll(RegExp(r'[\r\n]+'), '\n')
        .replaceAll(RegExp(r'(?<=[\u4e00-\u9fff]) (?=[\u4e00-\u9fff])'), '')
        .trim();
    final invoiceMark = RegExp('发票号码|价税合计|开票日期|销售方信息|电子发票').hasMatch(content);
    final orderMark = RegExp(
      '订单编号|订单号|下单时间|订单时间|订单日期|实付金额|实付款',
    ).hasMatch(content);
    final invoice = pdf || invoiceMark;
    final warnings = <String>[];
    final sources = <String, String>{};
    var multiple = multiPage;
    if (multiPage) warnings.add('多页 PDF 需要拆分或核对，请走手工录入');
    if (orderMark && invoiceMark) warnings.add('同时出现订单与发票信息，请核对类型');
    if (!orderMark && !invoiceMark) warnings.add('单据类型待确认');
    const sep = r'\s*[:：]?\s*';
    const amountPattern =
        r'[¥￥]?\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)(?![\d.,])';

    String? read(String label, String expression, {bool documentKey = false}) {
      final hits = <String, String>{};
      for (final match in RegExp(expression).allMatches(content)) {
        final value = match[1]!.trim();
        if (value.isNotEmpty) hits[value] = match[0]!.trim();
      }
      if (hits.length > 1) {
        warnings.add('发现多个$label，请核对原件');
        if (documentKey) multiple = true;
        return null;
      }
      if (hits.isEmpty) return null;
      sources[label] = hits.values.single;
      return hits.keys.single;
    }

    final reference = read(
      invoice ? '发票号码' : '订单号',
      (invoice ? r'(?:发票(?:号码|号))' : r'订单(?:编号|号码|号)') +
          sep +
          r'([A-Za-z0-9][A-Za-z0-9_-]*(?:[ ]\d+)*)',
      documentKey: true,
    );
    final name = read(
      invoice ? '销售方' : '商家',
      (invoice
              ? r'销售方(?:信息)?\s*[:：]?\s*(?:名称)?'
              : r'(?:商家|商户|店铺|餐厅)(?:名称|名)?') +
          sep +
          r'([^\n,，;；|]{1,96}?)(?=统一社会信用代码|纳税人识别号|地址|联系电话|订单号|下单时间|实付|开票日期|发票号码|价税合计|[\n,，;；|]|$)',
    );
    int? money(String label, String prefix, {bool key = false}) {
      final value = read(label, prefix + sep + amountPattern, documentKey: key);
      return value == null ? null : cents(value);
    }

    final total = invoice
        ? money('价税合计', r'(?:价税合计|[（(]?小写[）)]?)', key: true)
        : money(
            '实付金额',
            r'(?<!配送费)(?:实付(?:款|金额)?|实际支付(?:金额)?|已支付)(?:[（(]含配送费[）)])?',
            key: true,
          );
    final whenLabel = invoice ? '开票日期' : '订单日期';
    final dateLabel = invoice ? r'开票(?:日期|时间)' : r'(?:下单(?:日期|时间)|订单(?:日期|时间))';
    final rawDate = read(
      whenLabel,
      '$dateLabel$sep($_stamp)(?![0-9:：])',
      documentKey: true,
    );
    final when = rawDate == null ? null : date(rawDate);
    MealTime? meal;
    if (!invoice) {
      if (when != null && rawDate!.contains(RegExp('[:：]'))) {
        meal = DateFormatter.fromHourToMealTime(when.hour);
        sources['时段'] = '按下单时间划分';
      }
      final explicit = read('用餐时段', r'(?:用餐时段|餐时|餐次)' + sep + r'(早餐|午餐|晚餐)');
      if (explicit != null) {
        final selected = MealTime.values.firstWhere(
          (value) => DateFormatter.mealTimeToDisplayName(value) == explicit,
        );
        if (meal != null && meal != selected) warnings.add('餐时与下单时间不一致');
        meal = selected;
        sources['时段'] = explicit;
      }
    }

    return IntakeDraft(
      path: path,
      hash: hash,
      isInvoice: invoice,
      source: source ?? (pdf ? 'PDF 原文' : '本机 OCR'),
      evidence: text,
      amountCents: total != null && total > 0 ? total : null,
      deliveryCents: invoice
          ? null
          : money('实付配送费', r'(?:实付配送费|配送费实付|实际支付配送费)'),
      billableCents: invoice ? null : money('可开票金额', r'可开票金额'),
      number: reference?.replaceAll(' ', '') ?? '',
      name: name ?? '',
      date: when,
      mealType: meal,
      sources: sources,
      requiresReview: warnings.isNotEmpty,
      warnings: warnings,
      multiple: multiple,
    );
  }

  /// A suggestion can fill a gap. It cannot overwrite user corrections or
  /// the original reference, and always requires an explicit review.
  IntakeDraft merge(IntakeDraft original, OcrResult result, String source) {
    if (!result.success ||
        original.isInvoice != (result.type == OcrType.invoice)) {
      throw const FormatException('模型未能提取字段');
    }
    final invoice = original.isInvoice;
    final fields = {...original.sources};
    final warnings = <String>{...original.warnings};
    T? add<T>(String label, T? before, T? candidate) {
      if (candidate == null || candidate == before) return before;
      if (before != null) {
        warnings.add('$label与模型建议不同，请核对');
        return before;
      }
      fields[label] = source;
      return candidate;
    }

    String fill(String label, String existing, String? suggestion) {
      final value = suggestion?.trim() ?? '';
      return add(
            label,
            existing.isEmpty ? null : existing,
            value.isEmpty ? null : value,
          ) ??
          '';
    }

    final amount = invoice ? result.totalAmount : result.amount;
    final money = amount != null && amount.isFinite && amount > 0
        ? cents(amount.toString())
        : null;
    final raw = (invoice ? result.invoiceDate : result.orderTime) ?? '';
    final when = date(raw);
    final inferredMeal =
        !invoice && when != null && raw.contains(RegExp('[:：]'))
        ? DateFormatter.fromHourToMealTime(when.hour)
        : null;
    return original.copyWith(
      source: source,
      name: fill(
        invoice ? '销售方' : '商家',
        original.name,
        invoice ? result.sellerName : result.shopName,
      ),
      number: fill(
        invoice ? '发票号码' : '订单号',
        original.number,
        invoice ? result.invoiceNumber : result.orderNumber,
      ),
      amountCents: add(invoice ? '价税合计' : '实付金额', original.amountCents, money),
      date: add(invoice ? '开票日期' : '订单日期', original.date, when),
      mealType: add('时段', original.mealType, inferredMeal),
      sources: fields,
      warnings: [...warnings, '请对照原件核对模型建议'],
      requiresReview: true,
      checked: false,
      error: null,
    );
  }
}
