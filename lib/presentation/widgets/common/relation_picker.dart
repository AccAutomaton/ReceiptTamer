import 'package:material_ui/material_ui.dart';

import '../../../core/utils/date_formatter.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_bar.dart';
import '../../hyper/hyper_choices.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_progress.dart';
import 'app_card.dart';
import 'app_text_field.dart';
import 'date_range_picker.dart';
import 'empty_state.dart';
import 'floating_overlay_layout.dart';

/// The search field retains focus as controls move into the scroll view.
/// A pinned filter and a glass selection summary only occupy permanent space
/// when a full result can still fit between them.
class RelationPicker<T extends Object> extends StatelessWidget {
  const RelationPicker({
    super.key,
    required this.controller,
    required this.searchHint,
    required this.onSearch,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.start,
    required this.end,
    required this.onDates,
    required this.loading,
    required this.empty,
    required this.itemCount,
    required this.itemBuilder,
    this.selection,
    required this.pinned,
  });

  final TextEditingController controller;
  final String searchHint;
  final ValueChanged<String> onSearch;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final DateTime? start;
  final DateTime? end;
  final void Function(DateTime? start, DateTime? end) onDates;
  final bool loading;
  final EmptyState empty;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Widget? selection;
  final bool pinned;

  /// 由页面在 Scaffold 调整键盘高度前计算，标题栏和合计共用同一断点。
  static bool canPin(BuildContext context) {
    final media = MediaQuery.of(context);
    final height =
        media.size.height -
        media.padding.vertical -
        media.viewInsets.bottom -
        const HyperBar().preferredSize.height;
    return height >= 470 &&
        media.size.width - media.padding.horizontal >= 320 &&
        media.textScaler.scale(16) <= 22.4;
  }

  Future<void> _pickDates(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await LedgerRangePicker.dates(
      context,
      initialStartDate: start,
      initialEndDate: end,
    );
    if (result != null && context.mounted) {
      onDates(result.startDate, result.endDate);
    }
  }

  String get _dateLabel {
    final first = start == null ? '' : DateFormatter.formatDisplay(start!);
    final last = end == null ? '' : DateFormatter.formatDisplay(end!);
    if (first == last) return first;
    if (first.isEmpty) return '截至$last';
    if (last.isEmpty) return '$first起';
    return '$first 至 $last';
  }

  @override
  Widget build(BuildContext context) {
    final filters = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: HyperSegments<T>(
        options: options,
        selected: selected,
        onChanged: onChanged,
      ),
    );
    final controls = Column(
      key: GlobalObjectKey(controller),
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: AppTextField(
                  controller: controller,
                  hint: searchHint,
                  prefixIcon: const HyperIcon(Icons.search),
                  suffixIcon: controller.text.isEmpty
                      ? null
                      : HyperIconAction(
                          tooltip: '清除搜索',
                          icon: const HyperIcon(Icons.clear),
                          onPressed: () {
                            controller.clear();
                            onSearch('');
                          },
                        ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  onChanged: onSearch,
                  textInputAction: TextInputAction.search,
                  onSubmitted: onSearch,
                ),
              ),
              const SizedBox(width: 8),
              HyperIconAction(
                tone: HyperToolTone.tonal,
                tooltip: '日期筛选',
                onPressed: () => _pickDates(context),
                icon: const HyperIcon(Icons.date_range),
              ),
            ],
          ),
        ),
        if (start != null || end != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: HyperDateTag(
                label: Text(_dateLabel),
                onDeleted: () => onDates(null, null),
              ),
            ),
          ),
        filters,
      ],
    );
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          if (pinned) controls,
          Expanded(
            child: FloatingOverlayLayout(
              fadeTop: false,
              bottom: pinned ? selection : null,
              bodyBuilder: (context, padding) => CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (!pinned) SliverToBoxAdapter(child: controls),
                  if (!pinned && selection != null)
                    SliverToBoxAdapter(
                      child: AppCard(
                        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: selection!,
                      ),
                    ),
                  if (loading)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: HyperProgress()),
                      ),
                    )
                  else if (itemCount == 0)
                    SliverToBoxAdapter(child: empty)
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      sliver: SliverList.builder(
                        itemCount: itemCount,
                        itemBuilder: itemBuilder,
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: pinned && selection != null
                          ? padding.bottom
                          : MediaQuery.paddingOf(context).bottom + 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
