import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_parser.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_calendar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_editor.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';

import 'assistant_attachments.dart';
import 'assistant_rules.dart';

/// Edits a copy. The ledger is updated only after a separate review.
class IntakeEditor extends StatefulWidget {
  const IntakeEditor({super.key, required this.draft});
  final IntakeDraft draft;

  @override
  State<IntakeEditor> createState() => _IntakeEditorState();
}

class _Fields {
  _Fields(IntakeDraft? draft) {
    String money(int? cents) =>
        cents == null ? '' : (cents / 100).toStringAsFixed(2);
    name.text = draft?.name ?? '';
    amount.text = money(draft?.amountCents);
    date.text = draft?.date == null
        ? ''
        : DateFormatter.formatStorage(draft!.date!);
    number.text = draft?.number ?? '';
    delivery.text = money(draft?.deliveryCents);
    billable.text = money(draft?.billableCents);
    original = {
      for (final controller in [name, amount, date, number, delivery, billable])
        controller: controller.text,
    };
  }

  final name = TextEditingController();
  final amount = TextEditingController();
  final date = TextEditingController();
  final number = TextEditingController();
  final delivery = TextEditingController();
  final billable = TextEditingController();
  late final Map<TextEditingController, String> original;

  void dispose() {
    for (final controller in original.keys) {
      controller.dispose();
    }
  }
}

class _IntakeEditorState extends State<IntakeEditor> {
  final _form = GlobalKey<FormState>();
  late bool _invoice = widget.draft.isInvoice;
  late final _orderFields = _Fields(
    widget.draft.isInvoice ? null : widget.draft,
  );
  late final _invoiceFields = _Fields(
    widget.draft.isInvoice ? widget.draft : null,
  );
  _Fields get _fields => _invoice ? _invoiceFields : _orderFields;
  late MealTime? _meal = widget.draft.mealType;

  @override
  void dispose() {
    _orderFields.dispose();
    _invoiceFields.dispose();
    super.dispose();
  }

  void _apply() {
    if (!ReceiptEditor.validate(_form)) return;
    final draft = widget.draft;
    final originalDate = draft.date;
    final keepTime =
        _invoice == draft.isInvoice &&
        originalDate != null &&
        _fields.date.text.trim() == DateFormatter.formatStorage(originalDate);
    final adjusted = draft.copyWith(
      isInvoice: _invoice,
      amountCents: IntakeParser.cents(_fields.amount.text),
      name: _fields.name.text.trim(),
      date: keepTime ? originalDate : IntakeParser.date(_fields.date.text),
      mealType: _invoice ? null : _meal,
      number: _fields.number.text.trim(),
      deliveryCents: _invoice
          ? null
          : IntakeParser.cents(_fields.delivery.text),
      billableCents: _invoice
          ? null
          : IntakeParser.cents(_fields.billable.text),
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
      child: FormField<String>(
        initialValue: controller.text,
        autovalidateMode: AutovalidateMode.onUserInteraction,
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
        builder: (field) => AppTextField(
          label: label,
          controller: controller,
          onChanged: field.didChange,
          errorText: field.errorText,
          textInputAction: controller == _fields.number
              ? TextInputAction.done
              : TextInputAction.next,
          keyboardType: money
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          enableIMEPersonalizedLearning: false,
          hint: date ? '年-月-日' : null,
          suffixIcon: !date
              ? null
              : HyperIconAction(
                  tooltip: '选择日期',
                  onPressed: () async {
                    FocusManager.instance.primaryFocus?.unfocus();
                    final day = await showHyperDatePicker(
                      context: context,
                      initialDate: IntakeParser.date(controller.text),
                      firstDate: DateTime(1),
                      lastDate: DateTime(9999, 12, 31),
                    );
                    if (field.mounted && day != null) {
                      controller.text = DateFormatter.formatStorage(day);
                      field.didChange(controller.text);
                    }
                  },
                  icon: const HyperIcon(Icons.calendar_month_outlined),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final media = MediaQuery.of(context);
    final tight = media.viewInsets.bottom > 0 || media.size.height < 450;
    final attachment = AssistantAttachment(draft.path);
    const update = '更新草稿并查重';
    return ReceiptDraftGuard(
      originalText: {..._orderFields.original, ..._invoiceFields.original},
      otherChanges: _invoice != draft.isInvoice || _meal != draft.mealType,
      child: Form(
        key: _form,
        child: ReceiptPage(
          invoice: _invoice,
          bar: HyperBar(
            title: const Text('核对字段'),
            actions: [
              AssistantRules(
                title: '草稿规则',
                paragraphs: [
                  '空缺可以稍后补充。更新草稿后会在本机重新查重，不写入账本。',
                  if (!draft.isPdf) '切换类型会分别保留本次输入，更新时只采用当前类型。',
                ],
              ),
              if (tight)
                HyperIconAction(
                  tooltip: update,
                  tone: HyperToolTone.filled,
                  icon: const HyperIcon(Icons.check),
                  onPressed: _apply,
                ),
            ],
          ),
          footer: tight
              ? null
              : SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                    child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 612),
                        child: AppButton(
                          text: update,
                          onPressed: _apply,
                          isFullWidth: true,
                          borderRadius: 30,
                        ),
                      ),
                    ),
                  ),
                ),
          children: [
            AppCard(
              margin: EdgeInsets.zero,
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HyperPreference(
                    title: Text(attachment.name),
                    leading: const HyperIcon(Icons.visibility_outlined),
                    trailing: const HyperIcon(Icons.chevron_right_rounded),
                    onTap: () =>
                        previewAssistantAttachment(context, attachment),
                  ),
                  if (draft.evidence.isNotEmpty || draft.sources.isNotEmpty)
                    HyperDisclosure(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      title: const Text('识别依据与原文'),
                      children: [
                        for (final field in draft.sources.entries)
                          Text('${field.key} · ${field.value}'),
                        if (draft.evidence.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: SelectableText(draft.evidence),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (!draft.isPdf) ...[
              HyperSegments<bool>(
                options: const {false: '订单', true: '发票'},
                selected: _invoice,
                onChanged: (value) {
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() => _invoice = value);
                },
              ),
              const SizedBox(height: 12),
            ],
            AppCard(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
              child: Column(
                key: ValueKey(_invoice),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _field(_invoice ? '销售方' : '商家', _fields.name),
                  _field(
                    _invoice ? '价税合计' : '实付金额',
                    _fields.amount,
                    money: true,
                    positive: true,
                  ),
                  _field(_invoice ? '开票日期' : '订单日期', _fields.date, date: true),
                  if (!_invoice) ...[
                    MealTimeField(
                      value: _meal,
                      required: false,
                      onChanged: (value) => setState(() => _meal = value),
                      onClear: () => setState(() => _meal = null),
                    ),
                    const SizedBox(height: 14),
                    _field('实付配送费（可选）', _fields.delivery, money: true),
                    _field('可开票金额（可选）', _fields.billable, money: true),
                  ],
                  _field(_invoice ? '发票号码' : '订单号', _fields.number),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
