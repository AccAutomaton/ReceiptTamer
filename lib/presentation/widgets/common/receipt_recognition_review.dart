import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/intake_parser.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';

import 'app_notice.dart';
import 'glass_alert_dialog.dart';

enum _Field { amount, date, meal, name, number }

typedef _Change = ({String label, String before, String after});

/// Null fields mean "keep the form's current value".
typedef ReceiptSuggestions = ({
  String? amount,
  DateTime? date,
  MealTime? meal,
  String? name,
  String? number,
});

Future<ReceiptSuggestions?> reviewRecognition(
  BuildContext context,
  OcrResult result, {
  required String amount,
  required DateTime? date,
  MealTime? meal,
  required String name,
  required String number,
}) async {
  final invoice = result.type == OcrType.invoice;
  final (orderDate, inferredMeal) =
      DateFormatter.parseDateTimeToOrderDateAndMealTime(result.orderTime);
  final parsed = DateFormatter.parseReceiptTimestamp(
    (invoice ? result.invoiceDate : orderDate) ?? '',
  );
  final proposedDate = parsed == null ? null : DateUtils.dateOnly(parsed);
  final money = invoice ? result.totalAmount : result.amount;
  final proposedAmount =
      money != null &&
          money.isFinite &&
          money > 0 &&
          IntakeParser.cents(money.toString()) != null
      ? money.toStringAsFixed(2)
      : null;
  String clean(String? raw) =>
      (raw ?? '').replaceAll(RegExp(r'[\r\n]'), '').trim();
  final proposedName = clean(invoice ? result.sellerName : result.shopName);
  final proposedNumber = clean(
    invoice ? result.invoiceNumber : result.orderNumber,
  );

  final changes = <_Field, _Change>{};
  var valid = false;
  void add(_Field field, String label, String before, String after) {
    if (after.isEmpty) return;
    valid = true;
    if (before.trim() != after) {
      changes[field] = (label: label, before: before.trim(), after: after);
    }
  }

  if (proposedAmount != null) {
    add(
      _Field.amount,
      invoice ? '价税合计' : '实付金额',
      double.tryParse(amount) == money ? proposedAmount : amount,
      proposedAmount,
    );
  }
  if (proposedDate != null) {
    add(
      _Field.date,
      invoice ? '开票日期' : '日期',
      date == null ? '' : DateFormatter.formatDisplay(date),
      DateFormatter.formatDisplay(proposedDate),
    );
  }
  if (!invoice && inferredMeal != null) {
    add(
      _Field.meal,
      '时段',
      meal == null ? '' : DateFormatter.mealTimeToDisplayName(meal),
      DateFormatter.mealTimeToDisplayName(inferredMeal),
    );
  }
  add(_Field.name, invoice ? '销售方名称' : '店铺名称', name, proposedName);
  add(_Field.number, invoice ? '发票号码' : '订单号', number, proposedNumber);
  if (changes.isEmpty) {
    AppNotice.info(context, valid ? '识别结果与当前填写一致' : '未识别出有效内容，请手动填写');
    return null;
  }
  final blanks = {
    for (final entry in changes.entries)
      if (entry.value.before.isEmpty) entry.key,
  };
  final use = blanks.length == changes.length
      ? blanks
      : await showDialog<Set<_Field>>(
          context: context,
          builder: (_) =>
              _RecognitionReview(changes: changes, defaults: blanks),
        );
  if (use == null || use.isEmpty) return null;
  return (
    amount: use.contains(_Field.amount) ? proposedAmount : null,
    date: use.contains(_Field.date) ? proposedDate : null,
    meal: use.contains(_Field.meal) ? inferredMeal : null,
    name: use.contains(_Field.name) ? proposedName : null,
    number: use.contains(_Field.number) ? proposedNumber : null,
  );
}

class _RecognitionReview extends StatefulWidget {
  const _RecognitionReview({required this.changes, required this.defaults});
  final Map<_Field, _Change> changes;
  final Set<_Field> defaults;
  @override
  State<_RecognitionReview> createState() => _RecognitionReviewState();
}

class _RecognitionReviewState extends State<_RecognitionReview> {
  late final selected = {...widget.defaults};
  void _toggle(_Field field) => setState(() {
    if (!selected.remove(field)) selected.add(field);
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return GlassAlertDialog(
      title: const Text('核对识别结果'),
      contentPadding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in widget.changes.entries) ...[
            if (entry.key != widget.changes.keys.first)
              const HyperDivider(height: 1),
            Semantics(
              container: true,
              excludeSemantics: true,
              checked: selected.contains(entry.key),
              label: entry.value.label,
              value: entry.value.before.isEmpty
                  ? '识别为 ${entry.value.after}'
                  : '当前 ${entry.value.before}，识别为 ${entry.value.after}',
              onTap: () => _toggle(entry.key),
              child: HyperPreference(
                contentPadding: const EdgeInsetsDirectional.only(start: 5),
                onTap: () => _toggle(entry.key),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.value.label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (entry.value.before.isNotEmpty)
                          Text(entry.value.before),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (entry.value.before.isNotEmpty) ...[
                              HyperIcon(
                                Icons.arrow_forward,
                                size: 18,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                entry.value.after,
                                style: TextStyle(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                trailing: HyperCheck(
                  value: selected.contains(entry.key),
                  onChanged: (_) => _toggle(entry.key),
                ),
              ),
            ),
          ],
        ],
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        HyperAction(
          onPressed: selected.isEmpty
              ? null
              : () => Navigator.pop(context, selected),
          child: Text(selected.isEmpty ? '填入' : '填入 ${selected.length} 项'),
        ),
      ],
    );
  }
}
