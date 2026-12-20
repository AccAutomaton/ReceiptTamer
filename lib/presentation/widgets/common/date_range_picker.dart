import 'dart:math' as math;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_calendar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

/// Both bounds represent inclusive local calendar dates.
class LedgerDateRange {
  const LedgerDateRange({required this.startDate, required this.endDate});
  final DateTime startDate;
  final DateTime endDate;
}

/// The library date picker selects one day. Range mode reuses its theme,
/// calendar geometry and press feedback, with a continuous selection band.
class LedgerRangePicker extends StatefulWidget {
  const LedgerRangePicker._({required this.byMonth, this.start, this.end});

  final bool byMonth;
  final DateTime? start;
  final DateTime? end;

  static Future<LedgerDateRange?> dates(
    BuildContext context, {
    DateTime? initialStartDate,
    DateTime? initialEndDate,
  }) => showDialog<LedgerDateRange>(
    context: context,
    builder: (_) => LedgerRangePicker._(
      byMonth: false,
      start: initialStartDate,
      end: initialEndDate,
    ),
  );

  static Future<LedgerDateRange?> months(
    BuildContext context, {
    DateTime? initialStartMonth,
    DateTime? initialEndMonth,
  }) => showDialog<LedgerDateRange>(
    context: context,
    builder: (_) => LedgerRangePicker._(
      byMonth: true,
      start: initialStartMonth,
      end: initialEndMonth,
    ),
  );

  @override
  State<LedgerRangePicker> createState() => _LedgerRangePickerState();
}

class _LedgerRangePickerState extends State<LedgerRangePicker> {
  bool get _monthly => widget.byMonth;
  final _first = DateTime(2020);
  late final _last = _unit(DateTime.now());
  late final PageController _pages;
  final _calendarKey = GlobalKey();
  late int _page;
  DateTime? _start;
  DateTime? _end;
  late bool _editingStart;
  bool _explicitEndpoint = false;

  DateTime _unit(DateTime value) =>
      DateTime(value.year, value.month, _monthly ? 1 : value.day);
  DateTime? _initial(DateTime? date) {
    if (date == null) return null;
    final unit = _unit(date);
    return unit.isBefore(_first) || unit.isAfter(_last) ? null : unit;
  }

  int _index(DateTime d) => _monthly
      ? d.year - _first.year
      : (d.year - _first.year) * 12 + d.month - 1;
  DateTime _period(int i) =>
      _monthly ? DateTime(_first.year + i) : DateTime(_first.year, i + 1);
  bool get _complete => _start != null && _end != null;
  bool get _reversed => _complete && _end!.isBefore(_start!);

  @override
  void initState() {
    super.initState();
    _start = _initial(widget.start);
    _end = _initial(widget.end);
    _editingStart = _start == null || _end != null;
    _page = _index(_start ?? _end ?? _last);
    _pages = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _move(int page) {
    if (page == _page) return;
    if ((page - _page).abs() > 1 || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: MiuixDatePickerDefaults.monthSwitchDuration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _jump() async {
    final target = await showHyperPeriodPicker(
      context,
      current: _period(_page),
      first: _first,
      last: _last,
      yearOnly: _monthly,
    );
    if (mounted && target != null) _move(_index(target));
  }

  void _focus(bool start) {
    setState(() {
      _explicitEndpoint = true;
      _editingStart = start;
    });
    final date = start ? _start : _end;
    if (date != null) _move(_index(date));
  }

  void _pick(DateTime date) {
    setState(() {
      if (_editingStart) {
        if (!_monthly && !_explicitEndpoint && _complete) _end = null;
        _start = date;
      } else {
        _end = date;
      }
      // Day ranges allow picking the last day first. Month endpoints are
      // independently editable, retaining the explicit validation message.
      if (!_monthly && _reversed) {
        final former = _start;
        _start = _end;
        _end = former;
      }
      _editingStart = !_editingStart;
      _explicitEndpoint = false;
    });
  }

  void _confirm() {
    final end = _end!;
    Navigator.pop(
      context,
      LedgerDateRange(
        startDate: _start!,
        endDate: _monthly ? DateTime(end.year, end.month + 1, 0) : end,
      ),
    );
  }

  Widget _endpoint(bool start) {
    final value = start ? _start : _end;
    final name = (start ? '开始' : '结束') + (_monthly ? '月份' : '日期');
    final text = value == null
        ? name
        : _monthly
        ? DateFormatter.formatYearMonth(value)
        : DateFormatter.formatStorage(value);
    final active = _editingStart == start;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Semantics(
      button: true,
      selected: active,
      label: '$name，${value == null ? '未选择' : text}',
      excludeSemantics: true,
      onTap: () => _focus(start),
      child: HyperPress(
        onTap: () => _focus(start),
        scale: .97,
        borderRadius: BorderRadius.circular(18),
        child: MiuixSurface(
          cornerRadius: 18,
          color: active ? primary.withValues(alpha: .12) : Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                text,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: active ? primary : theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final split = size.width >= 480 && size.height < 520;
    final dense = split || size.height < 640;
    final title = Text(_monthly ? '选择月份范围' : '选择日期范围');
    final error = _reversed
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                '开始月份不能晚于结束月份',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          )
        : null;
    final buttons = [
      HyperAction(
        tone: HyperTone.text,
        onPressed: () => Navigator.pop(context),
        padding: split ? const EdgeInsets.all(6) : null,
        child: const Text('取消'),
      ),
      HyperAction(
        onPressed: _complete && !_reversed ? _confirm : null,
        padding: split ? const EdgeInsets.all(6) : null,
        child: const Text('确定'),
      ),
    ];
    if (split) {
      return LayoutBuilder(
        builder: (context, box) {
          const inset = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
          const padding = EdgeInsets.all(8);
          final height = (box.maxHeight - inset.vertical - padding.vertical)
              .clamp(0.0, 440.0);
          final width =
              math.min(800.0, box.maxWidth - inset.horizontal) -
              padding.horizontal;
          return GlassAlertDialog(
            maxWidth: 800,
            insetPadding: inset,
            contentPadding: padding,
            content: SizedBox(
              height: height,
              child: Row(
                children: [
                  SizedBox(
                    width: (width * .33).clamp(156.0, 250.0),
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.55,
                      child: Column(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Semantics(
                                      header: true,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: DefaultTextStyle.merge(
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleLarge,
                                          child: title,
                                        ),
                                      ),
                                    ),
                                  ),
                                  _endpoint(true),
                                  _endpoint(false),
                                  ?error,
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          HyperDialogActions(
                            child: Row(
                              children: [
                                Expanded(child: buttons.first),
                                const SizedBox(width: 6),
                                Expanded(child: buttons.last),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: _calendar(context, dense: true, split: true)),
                ],
              ),
            ),
          );
        },
      );
    }
    return GlassAlertDialog(
      title: title,
      titlePadding: dense ? const EdgeInsets.fromLTRB(12, 10, 12, 0) : null,
      contentPadding: EdgeInsets.fromLTRB(12, dense ? 6 : 12, 12, 0),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _endpoint(true)),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('—'),
              ),
              Expanded(child: _endpoint(false)),
            ],
          ),
          ?error,
          SizedBox(height: dense ? 6 : 10),
          _calendar(context, dense: dense),
        ],
      ),
      actions: buttons,
    );
  }

  Widget _calendar(
    BuildContext context, {
    required bool dense,
    bool split = false,
  }) {
    final colors = MiuixDatePickerColors.defaultColors(context);
    final scaler = MediaQuery.textScalerOf(context);
    final pageLabel = _period(_page);
    final columns = _monthly ? 3 : 7;
    final rowHeight = dense
        ? (_monthly ? 50.0 : 40.0)
        : math.max(_monthly ? 56.0 : 44.0, scaler.scale(16) * 1.6);
    final pages = LayoutBuilder(
      key: _calendarKey,
      builder: (context, box) => PageView.builder(
        controller: _pages,
        itemCount: _index(_last) + 1,
        onPageChanged: (v) => setState(() => _page = v),
        itemBuilder: (context, page) {
          final first = _period(page);
          final days = DateUtils.getDaysInMonth(first.year, first.month);
          final rows = _monthly ? 4 : (first.weekday - 1 + days + 6) ~/ 7;
          final height = (box.maxHeight / rows).clamp(
            split ? (_monthly ? 36.0 : 26.0) : rowHeight,
            rowHeight,
          );
          return SingleChildScrollView(
            primary: false,
            child: Column(
              children: [
                for (var r = 0; r < rows; r++)
                  SizedBox(
                    height: height,
                    child: Row(
                      children: [
                        for (var c = 0; c < columns; c++)
                          Expanded(
                            child: _cell(first, r * columns + c, colors),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: dense ? 1.45 : double.infinity,
      child: MiuixCard(
        insideMargin: EdgeInsets.all(dense ? 4 : 8),
        cornerRadius: 24,
        child: Column(
          children: [
            Row(
              children: [
                HyperIconAction(
                  tooltip: _monthly ? '上一年' : '上个月',
                  onPressed: _page > 0 ? () => _move(_page - 1) : null,
                  icon: const HyperIcon(Icons.chevron_left),
                ),
                Expanded(
                  child: HyperPress(
                    scale: .95,
                    onTap: _jump,
                    child: SizedBox(
                      height: 48,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _monthly
                                    ? '${pageLabel.year}年'
                                    : DateFormatter.formatYearMonth(pageLabel),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const HyperIcon(
                                Icons.keyboard_arrow_down,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                HyperIconAction(
                  tooltip: _monthly ? '下一年' : '下个月',
                  onPressed: _page < _index(_last)
                      ? () => _move(_page + 1)
                      : null,
                  icon: const HyperIcon(Icons.chevron_right),
                ),
              ],
            ),
            if (!_monthly)
              Padding(
                padding: EdgeInsets.symmetric(vertical: dense ? 2 : 8),
                child: Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: Center(
                          child: Text(
                            '一二三四五六日'[i],
                            style: TextStyle(
                              fontSize: dense ? 12 : 13,
                              color: i > 4
                                  ? colors.weekendWeekdayColor
                                  : colors.weekdayColor,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (split)
              Expanded(child: pages)
            else
              SizedBox(height: rowHeight * (_monthly ? 4 : 6), child: pages),
          ],
        ),
      ),
    );
  }

  Widget _cell(DateTime first, int index, MiuixDatePickerColors colors) {
    final unit = _monthly
        ? DateTime(first.year, index + 1)
        : DateTime(first.year, first.month, index + 2 - first.weekday);
    if (!_monthly && unit.month != first.month) return const SizedBox.shrink();
    final enabled = !unit.isAfter(_last);
    final endpoint = unit == _start || unit == _end;
    final within =
        _complete &&
        !_reversed &&
        !unit.isBefore(_start!) &&
        !unit.isAfter(_end!);
    final weekend = !_monthly && unit.weekday >= 6;
    final ink = endpoint
        ? colors.selectedDayTextColor
        : !enabled
        ? colors.disabledDayColor
        : within
        ? colors.selectedDayColor
        : weekend
        ? colors.weekendDayColor
        : colors.dayColor;
    final label = _monthly
        ? DateFormatter.formatYearMonth(unit)
        : DateFormatter.formatDisplayWithWeekday(unit);
    const radius = MiuixDatePickerDefaults.cellCornerRadius;
    final select = enabled ? () => _pick(unit) : null;
    const cap = Radius.circular(24);
    final beginsRow = _monthly
        ? index % 3 == 0
        : index % 7 == 0 || unit.day == 1;
    final endsRow = _monthly
        ? index % 3 == 2
        : index % 7 == 6 ||
              unit.day == DateUtils.getDaysInMonth(unit.year, unit.month);
    return Semantics(
      label: label,
      selected: endpoint || within,
      button: true,
      enabled: enabled,
      onTap: select,
      excludeSemantics: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (within &&
              _start != _end &&
              !(unit == _start && endsRow) &&
              !(unit == _end && beginsRow))
            Positioned.fill(
              top: 3,
              bottom: 3,
              child: FractionallySizedBox(
                widthFactor: endpoint ? 0.5 : 1,
                alignment: unit == _start
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.selectedDayColor.withValues(alpha: .11),
                    borderRadius: BorderRadius.horizontal(
                      left: beginsRow ? cap : Radius.zero,
                      right: endsRow ? cap : Radius.zero,
                    ),
                  ),
                ),
              ),
            ),
          HyperPress(
            onTap: select,
            scale: .91,
            borderRadius: BorderRadius.circular(radius),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: MiuixSurface(
                cornerRadius: radius,
                color: endpoint ? colors.selectedDayColor : Colors.transparent,
                border: unit == _last && !endpoint
                    ? Border.all(color: colors.todayBorderColor)
                    : null,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _monthly ? '${unit.month}月' : '${unit.day}',
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.15,
                          fontWeight: endpoint
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
