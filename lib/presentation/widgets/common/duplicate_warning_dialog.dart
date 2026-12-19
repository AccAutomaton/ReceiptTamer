import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';

import '../../../core/utils/date_formatter.dart';
import '../../../data/services/duplicate_detection_service.dart';
import 'glass_alert_dialog.dart';

Future<bool> showDuplicateWarningDialog(
  BuildContext context, {
  required DuplicateCheckReport report,
  required ValueChanged<DuplicateRecordSnapshot> onOpenRecord,
}) async {
  // Keep the strongest match first. Order and invoice IDs are independent.
  final grouped = <(DuplicateRecordType, Object), _MatchGroup>{};
  for (final match in [
    ...report.identicalAttachments,
    ...report.sameReferences,
    ...report.suspectedFields,
  ]) {
    final record = match.record;
    final key = (record.type, record.id ?? record);
    (grouped[key] ??= _MatchGroup(record)).rules.add(match.rule);
  }

  final shouldSave = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      void openRecord(DuplicateRecordSnapshot record) {
        Navigator.pop(dialogContext, false);
        onOpenRecord(record);
      }

      return GlassAlertDialog(
        title: Text(report.hasStrongWarning ? '发现相同附件' : '发现可能重复的记录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _RecordComparison(record: report.candidate),
            for (final group in grouped.values) ...[
              const HyperDivider(height: 22),
              _RecordComparison(
                record: group.record,
                rules: group.rules,
                onOpen: group.record.id == null
                    ? null
                    : () => openRecord(group.record),
              ),
            ],
          ],
        ),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('仍然保存'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('返回核对'),
          ),
        ],
      );
    },
  );

  return shouldSave == true;
}

class _MatchGroup {
  _MatchGroup(this.record);
  final DuplicateRecordSnapshot record;
  final rules = <DuplicateRule>{};
}

class _RecordComparison extends StatelessWidget {
  const _RecordComparison({
    required this.record,
    this.rules = const {},
    this.onOpen,
  });

  final DuplicateRecordSnapshot record;
  final Set<DuplicateRule> rules;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = record.typeLabel;
    final label = rules.isEmpty
        ? '本次$type'
        : '已有$type${record.id == null ? '' : ' #${record.id}'}';
    final meta = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final date = record.date?.trim();
    return Semantics(
      container: true,
      button: onOpen != null,
      hint: onOpen == null ? null : '查看已有$type',
      child: HyperPress(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 4,
              spacing: 10,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(label, style: theme.textTheme.titleMedium),
                    ),
                    if (onOpen != null)
                      HyperIcon(
                        Icons.chevron_right,
                        color: colors.onSurfaceVariant,
                        size: 18,
                      ),
                  ],
                ),
                Text(
                  DateFormatter.formatAmount(record.amount),
                  style: AppTypography.amount(context, fontSize: 18),
                ),
              ],
            ),
            if (record.merchant.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(record.merchant),
            ],
            if (record.referenceNumber.isNotEmpty ||
                (date != null && date.isNotEmpty)) ...[
              const SizedBox(height: 3),
              Wrap(
                spacing: 12,
                runSpacing: 2,
                children: [
                  if (date != null && date.isNotEmpty)
                    Text(_displayDate(date), style: meta),
                  if (record.referenceNumber.isNotEmpty)
                    Text('$type号 ${record.referenceNumber}', style: meta),
                ],
              ),
            ],
            if (rules.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final rule in rules)
                    Text(
                      switch (rule) {
                        DuplicateRule.identicalAttachment => '附件完全相同',
                        DuplicateRule.sameReference => '$type号相同',
                        DuplicateRule.suspectedFields =>
                          '${record.type == DuplicateRecordType.order ? '店铺' : '销售方'}、日期、金额相同',
                      },
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: rule == DuplicateRule.identicalAttachment
                            ? colors.error
                            : colors.primary,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _displayDate(String value) {
  final date = DateTime.tryParse(value);
  return date == null ? value : DateFormatter.formatDisplay(date);
}
