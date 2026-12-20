import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/utils/persistent_selection.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

/// 固定本次核对的行与顺序，取消勾选后可原地选回。
Future<int?> reviewQuickExport<T>(
  BuildContext context, {
  required String name,
  required String unit,
  required PersistentSelection<T> selection,
  required Set<int?> visible,
  required double Function(T item) amount,
  required void Function(T item) toggle,
  required Widget Function(
    T item,
    bool hidden,
    VoidCallback select,
    VoidCallback details,
  )
  row,
}) async {
  if (selection.isEmpty) return null;
  FocusManager.instance.primaryFocus?.unfocus();
  final revision = LedgerCoordinator.revision;
  final entries = selection.entries;
  final records = [
    ...entries.where((entry) => !visible.contains(entry.key)),
    ...entries.where((entry) => visible.contains(entry.key)),
  ];
  final id = await showGlassContentBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    builder: (sheet) => ValueListenableBuilder<int>(
      valueListenable: LedgerCoordinator.changed,
      builder: (context, current, _) {
        if (current != revision) {
          return HyperAction(
            onPressed: () => Navigator.pop(sheet),
            child: const Text('账本已更新，重新核对'),
          );
        }
        return StatefulBuilder(
          builder: (context, update) {
            final theme = Theme.of(context);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 2,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                              '已选$name ${selection.length} $unit',
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              DateFormatter.formatAmount(selection.sum(amount)),
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                    HyperIconAction(
                      tooltip: '关闭',
                      icon: const HyperIcon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(sheet),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: records.length,
                      separatorBuilder: (_, _) => const HyperDivider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = records[index];
                        return row(
                          entry.value,
                          !visible.contains(entry.key),
                          () {
                            if (LedgerCoordinator.revision != revision) return;
                            toggle(entry.value);
                            update(() {});
                          },
                          () => Navigator.pop(sheet, entry.key),
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
  return LedgerCoordinator.revision == revision ? id : null;
}
