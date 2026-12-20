import 'dart:math' as math;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/date_formatter.dart';
import '../widgets/common/glass_alert_dialog.dart';
import 'hyper_action.dart';
import 'hyper_icon.dart';
import 'hyper_input.dart';

/// Manual entry and the Miuix monthly calendar share one pending selection.
/// A date is committed only when the user confirms the dialog.
Future<DateTime?> showHyperDatePicker({
  required BuildContext context,
  required DateTime firstDate,
  required DateTime lastDate,
  DateTime? initialDate,
  String? title,
  bool Function(DateTime)? selectableDayPredicate,
  String unavailableDayMessage = '该日期不可选',
}) {
  final start = DateUtils.dateOnly(firstDate);
  final end = DateUtils.dateOnly(lastDate);
  final initial = DateUtils.dateOnly(initialDate ?? DateTime.now());
  return showDialog<DateTime>(
    context: context,
    builder: (_) => _CalendarDialog(
      title: title,
      selectableDayPredicate: selectableDayPredicate,
      unavailableDayMessage: unavailableDayMessage,
      start: start,
      end: end,
      initial: initial.isBefore(start)
          ? start
          : initial.isAfter(end)
          ? end
          : initial,
    ),
  );
}

class _CalendarDialog extends StatefulWidget {
  const _CalendarDialog({
    required this.start,
    required this.end,
    required this.initial,
    required this.selectableDayPredicate,
    required this.unavailableDayMessage,
    this.title,
  });
  final String? title;
  final DateTime start;
  final DateTime end;
  final DateTime initial;
  final bool Function(DateTime)? selectableDayPredicate;
  final String unavailableDayMessage;

  @override
  State<_CalendarDialog> createState() => _CalendarDialogState();
}

class _CalendarDialogState extends State<_CalendarDialog> {
  late DateTime _date = widget.initial;
  late DateTime _displayed = _date;
  final _controller = TextEditingController();
  bool _typing = false;
  String? _error;
  int _calendarKey = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _selectable(DateTime day) =>
      widget.selectableDayPredicate?.call(day) ?? true;

  bool _validate() {
    if (!_typing) return _selectable(_date);
    final raw = _controller.text.trim();
    final match = RegExp(
      r'^(\d{4})(?:[-./年](\d{1,2})[-./月](\d{1,2})日?|(\d{2})(\d{2}))$',
    ).firstMatch(raw);
    if (match != null) {
      final year = int.parse(match[1]!);
      final month = int.parse(match[2] ?? match[4]!);
      final day = int.parse(match[3] ?? match[5]!);
      final parsed = DateTime(year, month, day);
      if (parsed.year == year && parsed.month == month && parsed.day == day) {
        if (!_selectable(parsed)) {
          setState(() => _error = widget.unavailableDayMessage);
          return false;
        }
        if (!parsed.isBefore(widget.start) && !parsed.isAfter(widget.end)) {
          _date = parsed;
          return true;
        }
        setState(
          () => _error =
              '可选范围为 ${DateFormatter.formatStorage(widget.start)} 至 ${DateFormatter.formatStorage(widget.end)}',
        );
        return false;
      }
    }
    setState(() => _error = '请填写有效日期');
    return false;
  }

  void _toggle() {
    if (!_validate()) return;
    if (!_typing) {
      final text = DateFormatter.formatStorage(_date);
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: 0, extentOffset: text.length),
      );
    }
    setState(() {
      _typing = !_typing;
      _displayed = _date;
      _error = null;
    });
  }

  // Preserve the day when possible, otherwise use the last available day
  // in the chosen month. Never enable a jump into an empty month.
  DateTime? _dayInMonth(DateTime month) {
    final first = DateUtils.isSameMonth(month, widget.start)
        ? widget.start.day
        : 1;
    final last = DateUtils.isSameMonth(month, widget.end)
        ? widget.end.day
        : DateUtils.getDaysInMonth(month.year, month.month);
    final preferred = DateTime(
      month.year,
      month.month,
      _date.day.clamp(first, last),
    );
    if (_selectable(preferred)) return preferred;
    for (var day = last; day >= first; day--) {
      final date = DateTime(month.year, month.month, day);
      if (_selectable(date)) return date;
    }
    return null;
  }

  Future<void> _jump() async {
    final month = await showHyperPeriodPicker(
      context,
      current: _displayed,
      first: widget.start,
      last: widget.end,
      selectableMonthPredicate: (month) => _dayInMonth(month) != null,
    );
    if (!mounted || month == null) return;
    final date = _dayInMonth(month);
    if (date == null) return;
    setState(() {
      _date = date;
      _displayed = date;
      _calendarKey++;
    });
  }

  void _confirm() {
    if (_validate()) Navigator.pop(context, _date);
  }

  bool get _singleMonth =>
      widget.selectableDayPredicate != null &&
      DateUtils.isSameMonth(widget.start, widget.end);

  MiuixDatePickerColors? _calendarColors(BuildContext context) {
    if (widget.selectableDayPredicate == null) return null;
    final colors = MiuixDatePickerColors.defaultColors(context);
    final disabled = MediaQuery.highContrastOf(context)
        ? colors.disabledDayColor
        : colors.dayColor.withValues(alpha: .38);
    // Miuix otherwise outlines today even when it cannot be selected.
    final today = DateUtils.dateOnly(DateTime.now());
    return MiuixDatePickerColors(
      backgroundColor: colors.backgroundColor,
      headerColor: colors.headerColor,
      weekdayColor: colors.weekdayColor,
      weekendWeekdayColor: colors.weekendWeekdayColor,
      dayColor: colors.dayColor,
      weekendDayColor: colors.weekendDayColor,
      outOfMonthDayColor: colors.outOfMonthDayColor,
      selectedDayColor: colors.selectedDayColor,
      selectedDayTextColor: colors.selectedDayTextColor,
      todayBorderColor: _selectable(today)
          ? colors.todayBorderColor
          : Colors.transparent,
      disabledDayColor: disabled,
      navigationIconColor: _singleMonth ? disabled : colors.navigationIconColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = Text(
      _typing ? '输入日期' : DateFormatter.formatDisplayWithWeekday(_date),
      textAlign: TextAlign.start,
      style: widget.title == null
          ? null
          : Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
    );
    return GlassAlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      title: Row(
        children: [
          Expanded(
            child: widget.title == null
                ? selection
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title!),
                      const SizedBox(height: 4),
                      selection,
                    ],
                  ),
          ),
          HyperIconAction(
            tooltip: _typing ? '显示日历' : '手动输入日期',
            onPressed: _toggle,
            icon: HyperIcon(
              _typing ? Icons.calendar_month_outlined : Icons.edit_outlined,
            ),
          ),
        ],
      ),
      content: _typing
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                MiuixInputHost(
                  editable: true,
                  child: MiuixTextField(
                    label: '年-月-日',
                    controller: _controller,
                    autofocus: true,
                    singleLine: true,
                    maxLines: 1,
                    keyboardType: TextInputType.datetime,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _confirm(),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
              ],
            )
          : LayoutBuilder(
              builder: (context, box) {
                // The library lays out the seven fixed columns and the month heading
                // on one line. Only the grid is width-limited, never the chosen date.
                final type = MiuixTheme.of(context).textStyles;
                final measure = TextPainter(
                  textDirection: Directionality.of(context),
                  maxLines: 1,
                );
                double maxScale(
                  String sample,
                  TextStyle style,
                  double width,
                  double height,
                ) {
                  measure.text = TextSpan(
                    text: sample,
                    style: style.copyWith(fontWeight: FontWeight.bold),
                  );
                  measure.layout();
                  return math.min(
                    width / measure.width,
                    height / measure.height,
                  );
                }

                final inner =
                    box.maxWidth -
                    MiuixDatePickerDefaults.insideMargin.horizontal;
                // Two navigation buttons, heading padding, caret and gap.
                final heading = maxScale(
                  '8888年 12月',
                  type.title4,
                  inner - 2 * MiuixDatePickerDefaults.navButtonSize - 48,
                  MiuixDatePickerDefaults.headerHeight - 16,
                );
                final day = maxScale(
                  '28',
                  type.body1,
                  inner / 7 - 4,
                  MiuixDatePickerDefaults.cellHeight - 4,
                );
                measure.dispose();
                final scale = math.min(heading, day).clamp(.5, 1.5);
                return MediaQuery.withClampedTextScaling(
                  maxScaleFactor: scale,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      final metrics = n.metrics;
                      if (metrics is PageMetrics && metrics.page != null) {
                        _displayed = DateTime(
                          widget.start.year,
                          widget.start.month + metrics.page!.round(),
                        );
                      }
                      return false;
                    },
                    child: MiuixDatePicker(
                      key: ValueKey(_calendarKey),
                      initialDate: _date,
                      firstDate: widget.start,
                      lastDate: widget.end,
                      selectableDayPredicate: widget.selectableDayPredicate,
                      showOutOfMonthDays: false,
                      colors: _calendarColors(context),
                      onHeaderTap: _singleMonth ? null : _jump,
                      onDateChanged: (value) => setState(() => _date = value),
                    ),
                  ),
                );
              },
            ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        HyperAction(onPressed: _confirm, child: const Text('确定')),
      ],
    );
  }
}

/// Jump directly across years without discarding a range or confirming a day.
Future<DateTime?> showHyperPeriodPicker(
  BuildContext context, {
  required DateTime current,
  required DateTime first,
  required DateTime last,
  bool yearOnly = false,
  bool Function(DateTime)? selectableMonthPredicate,
}) {
  int year = current.year.clamp(first.year, last.year);
  int month = current.month;
  return showDialog<DateTime>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final minMonth = year == first.year ? first.month : 1;
        final maxMonth = year == last.year ? last.month : 12;
        final selectedMonth = month.clamp(minMonth, maxMonth);
        final period = DateTime(year, selectedMonth);
        final size = MediaQuery.sizeOf(context);
        final split = size.width >= 440 && size.height < 460;
        final title = Text(yearOnly ? '选择年份' : '选择月份');
        final wheels = Row(
          children: [
            Expanded(
              flex: 3,
              child: _PeriodWheel(
                label: '年',
                min: first.year,
                max: last.year,
                value: year,
                onChanged: (v) => update(() => year = v),
              ),
            ),
            if (!yearOnly)
              Expanded(
                flex: 2,
                child: _PeriodWheel(
                  label: '月',
                  min: minMonth,
                  max: maxMonth,
                  value: selectedMonth,
                  onChanged: (v) => update(() => month = v),
                ),
              ),
          ],
        );
        final buttons = [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          HyperAction(
            onPressed: selectableMonthPredicate?.call(period) == false
                ? null
                : () => Navigator.pop(context, period),
            child: const Text('确定'),
          ),
        ];
        if (!split) {
          return GlassAlertDialog(
            title: title,
            content: wheels,
            actions: buttons,
          );
        }
        // Dragging over the wheel changes its value. Keep both actions
        // accessible without having to scroll the enclosing dialog.
        return GlassAlertDialog(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 10,
          ),
          content: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.45,
            child: Row(
              children: [
                SizedBox(
                  width: 136,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: DefaultTextStyle.merge(
                            style: Theme.of(context).textTheme.titleLarge,
                            child: title,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      HyperDialogActions(child: buttons.first),
                      const SizedBox(height: 8),
                      HyperDialogActions(child: buttons.last),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: wheels),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _PeriodWheel extends StatelessWidget {
  const _PeriodWheel({
    required this.label,
    required this.min,
    required this.max,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final int min;
  final int max;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    String format(int v) => '$v$label';
    return LayoutBuilder(
      builder: (context, box) {
        final font = math.min(
          MediaQuery.textScalerOf(context).scale(22),
          box.maxWidth / (label == '年' ? 4 : 3),
        );
        return Semantics(
          value: format(value),
          increasedValue: value < max ? format(value + 1) : null,
          decreasedValue: value > min ? format(value - 1) : null,
          onIncrease: value < max ? () => onChanged(value + 1) : null,
          onDecrease: value > min ? () => onChanged(value - 1) : null,
          excludeSemantics: true,
          child: MediaQuery.withNoTextScaling(
            child: MiuixNumberPicker(
              value: value,
              min: min,
              max: max,
              enabled: min != max,
              onValueChanged: onChanged,
              label: format,
              textStyle: TextStyle(fontSize: font),
              visibleItemCount:
                  MediaQuery.sizeOf(context).height < 360 ||
                      (MediaQuery.sizeOf(context).width < 440 &&
                          MediaQuery.sizeOf(context).height < 500)
                  ? 3
                  : 5,
              itemHeight: math.max(48, font * 1.45),
            ),
          ),
        );
      },
    );
  }
}
