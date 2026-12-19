import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_parser.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';

/// Edits a copy. A dismissed sheet cannot mutate the attachment or the ledger.
class IntakeEditor extends StatefulWidget {
  const IntakeEditor({super.key, required this.draft});
  final IntakeDraft draft;

  @override
  State<IntakeEditor> createState() => _IntakeEditorState();
}

class _IntakeEditorState extends State<IntakeEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _date = TextEditingController();
  final _number = TextEditingController();
  final _delivery = TextEditingController();
  final _billable = TextEditingController();
  late bool _invoice;
  MealTime? _meal;

  @override
  void initState() {
    super.initState();
    _load(widget.draft.isInvoice);
  }

  void _load(bool invoice) {
    _invoice = invoice;
    final d = invoice == widget.draft.isInvoice ? widget.draft : null;
    String money(int? value) =>
        value == null ? '' : (value / 100).toStringAsFixed(2);
    _name.text = d?.name ?? '';
    _amount.text = money(d?.amountCents);
    _date.text = d?.date == null ? '' : DateFormatter.formatStorage(d!.date!);
    _number.text = d?.number ?? '';
    _meal = d?.mealType;
    _delivery.text = money(d?.deliveryCents);
    _billable.text = money(d?.billableCents);
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _amount,
      _date,
      _number,
      _delivery,
      _billable,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    if (!_form.currentState!.validate()) return;
    final draft = widget.draft;
    final originalDate = draft.date;
    final keepTime =
        _invoice == draft.isInvoice &&
        originalDate != null &&
        _date.text.trim() == DateFormatter.formatStorage(originalDate);
    final adjusted = draft.copyWith(
      isInvoice: _invoice,
      amountCents: IntakeParser.cents(_amount.text),
      name: _name.text.trim(),
      date: keepTime ? originalDate : IntakeParser.date(_date.text),
      mealType: _invoice ? null : _meal,
      number: _number.text.trim(),
      deliveryCents: _invoice ? null : IntakeParser.cents(_delivery.text),
      billableCents: _invoice ? null : IntakeParser.cents(_billable.text),
      checked: false,
      requiresReview: false,
      source: '手工核对',
      warnings: const [],
      duplicates: const [],
      error: null,
    );
    Navigator.pop(context, adjusted);
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool money = false,
    bool positive = false,
    bool date = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          hintText: date ? '年-月-日' : null,
          suffixIcon: !date
              ? null
              : HyperIconAction(
                  tooltip: '选择日期',
                  onPressed: () async {
                    final day = await showDatePicker(
                      context: context,
                      initialDate: IntakeParser.date(controller.text),
                      firstDate: DateTime(1),
                      lastDate: DateTime(9999, 12, 31),
                    );
                    if (mounted && day != null) {
                      controller.text = DateFormatter.formatStorage(day);
                    }
                  },
                  icon: const HyperIcon(Icons.calendar_month_outlined),
                ),
        ),
        keyboardType: money
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        enableIMEPersonalizedLearning: false,
        validator: (value) {
          final raw = value?.trim() ?? '';
          if (raw.isEmpty) return null;
          if (date && IntakeParser.date(raw) == null) return '请填写有效日期';
          if (money) {
            final cents = IntakeParser.cents(raw);
            if (cents == null || positive && cents <= 0) {
              return '请填写有效金额，最多两位小数';
            }
          }
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          4,
          6,
          4,
          MediaQuery.viewInsetsOf(context).bottom + 8,
        ),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('核对单据', style: theme.textTheme.titleLarge),
              const SizedBox(height: 6),
              const Text('空缺可以稍后补充。修改仅保留在草稿中。'),
              if (draft.evidence.isNotEmpty || draft.sources.isNotEmpty)
                HyperDisclosure(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('识别依据与原文'),
                  children: [
                    for (final field in draft.sources.entries)
                      Text('${field.key} · ${field.value}'),
                    if (draft.evidence.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: SelectableText(draft.evidence),
                      ),
                  ],
                ),
              if (!draft.isPdf)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final value in [false, true])
                      ChoiceChip(
                        selected: value == _invoice,
                        label: Text(value ? '发票' : '订单'),
                        onSelected: (selected) {
                          if (selected) setState(() => _load(value));
                        },
                      ),
                  ],
                ),
              const SizedBox(height: 14),
              _field(_invoice ? '销售方' : '商家', _name),
              _field(
                _invoice ? '价税合计' : '实付金额',
                _amount,
                money: true,
                positive: true,
              ),
              _field(_invoice ? '开票日期' : '订单日期', _date, date: true),
              if (!_invoice) ...[
                Text('用餐时段', style: theme.textTheme.labelLarge),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final value in MealTime.values)
                      ChoiceChip(
                        selected: _meal == value,
                        label: Text(DateFormatter.mealTimeToDisplayName(value)),
                        onSelected: (selected) =>
                            setState(() => _meal = selected ? value : null),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _field('实付配送费（可选）', _delivery, money: true),
                _field('可开票金额（可选）', _billable, money: true),
              ],
              _field(_invoice ? '发票号码' : '订单号', _number),
              HyperAction(onPressed: _apply, child: const Text('更新草稿并查重')),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
