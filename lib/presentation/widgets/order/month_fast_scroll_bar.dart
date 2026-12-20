import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

/// Reveals a lazily built month sheet without assuming fixed row heights.
///
/// The first jump uses item counts only to bring the target sliver into the
/// viewport cache. Once its [GlobalKey] has a context, [Scrollable.ensureVisible]
/// performs the precise alignment. This remains accurate when text scaling
/// changes the actual height of headers and entries.
Future<void> revealMonthAnchor({
  required ScrollController controller,
  required int targetIndex,
  required List<GlobalKey> anchors,
  required List<int> itemCounts,
  required Duration duration,
  bool Function()? isCurrent,
}) async {
  if (!controller.hasClients ||
      targetIndex < 0 ||
      targetIndex >= anchors.length ||
      anchors.length != itemCounts.length) {
    return;
  }

  bool requestIsCurrent() =>
      controller.hasClients && (isCurrent?.call() ?? true);

  Future<bool> alignBuiltAnchor() async {
    final anchorContext = anchors[targetIndex].currentContext;
    if (anchorContext == null || !requestIsCurrent()) return false;
    await Scrollable.ensureVisible(
      anchorContext,
      alignment: 0,
      duration: duration,
      curve: Curves.easeInOut,
    );
    // Initially an offscreen month only knows its first row's height.
    // Traversing the intervening months replaces estimates with actual
    // extents. Align again after layout, including for reduced motion.
    for (var i = 0; i < anchors.length && requestIsCurrent(); i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!requestIsCurrent() || !anchorContext.mounted) break;
      final position = controller.position;
      if (position.isScrollingNotifier.value) break;
      final offset = position.pixels;
      await Scrollable.ensureVisible(anchorContext);
      if ((position.pixels - offset).abs() < .5) break;
    }
    return true;
  }

  if (await alignBuiltAnchor() || !requestIsCurrent()) return;

  final position = controller.position;
  final totalWeight = itemCounts.fold<double>(
    0,
    (sum, count) => sum + (count < 0 ? 0 : count) + 1,
  );
  final precedingWeight = itemCounts
      .take(targetIndex)
      .fold<double>(0, (sum, count) => sum + (count < 0 ? 0 : count) + 1);
  final estimatedContentExtent =
      position.maxScrollExtent + position.viewportDimension;
  final estimatedOffset = totalWeight <= 0
      ? 0.0
      : estimatedContentExtent * precedingWeight / totalWeight;
  controller.jumpTo(estimatedOffset.clamp(0.0, position.maxScrollExtent));

  for (var attempt = 0; attempt < 12 && requestIsCurrent(); attempt++) {
    await WidgetsBinding.instance.endOfFrame;
    if (await alignBuiltAnchor() || !requestIsCurrent()) return;

    final builtIndices = <int>[
      for (var index = 0; index < anchors.length; index++)
        if (anchors[index].currentContext != null) index,
    ];
    if (builtIndices.isEmpty) return;

    final currentPosition = controller.position;
    final moveForward = targetIndex > builtIndices.last;
    final moveBackward = targetIndex < builtIndices.first;
    if (!moveForward && !moveBackward) return;

    final direction = moveForward ? 1.0 : -1.0;
    final nextOffset =
        (currentPosition.pixels +
                currentPosition.viewportDimension * 0.82 * direction)
            .clamp(0, currentPosition.maxScrollExtent);
    if ((nextOffset - currentPosition.pixels).abs() < 0.5) return;
    controller.jumpTo(nextOffset.toDouble());
  }
}

String _label(DateTime? date) =>
    date == null ? '日期不详' : '${date.year}年${date.month}月';

/// An overlay in the existing sheet margin. Only the moving handle can
/// receive touches. Even when it fades out the adjustable action remains
/// available to screen readers.
class MonthFastScrollBar extends StatefulWidget {
  MonthFastScrollBar({
    super.key,
    required this.controller,
    required this.months,
    required this.visibleIndex,
    required this.onJumpToIndex,
    required this.onScrubbing,
    this.visibleDay,
  }) : assert(months.isNotEmpty);

  static const handleKey = ValueKey('ledger-month-handle');

  final ScrollController controller;
  final List<DateTime?> months;
  final int visibleIndex;
  final ValueChanged<int> onJumpToIndex;
  final ValueChanged<bool> onScrubbing;
  final int? visibleDay;

  @override
  State<MonthFastScrollBar> createState() => _MonthFastScrollBarState();
}

class _MonthFastScrollBarState extends State<MonthFastScrollBar> {
  static const _height = 56.0;
  Timer? _timer;
  bool _quickTap = false;
  bool _shown = false;
  double? _grabOffset;
  double? _dragFraction;

  MiuixScrollBarAdapter get _adapter =>
      MiuixScrollBarAdapter(widget.controller);

  int get _index => widget.visibleIndex.clamp(0, widget.months.length - 1);

  double get _fraction {
    if (!widget.controller.hasClients ||
        !widget.controller.position.hasContentDimensions) {
      return 0;
    }
    final adapter = _adapter;
    if (adapter.maxScrollOffset <= 0) return 0;
    return (adapter.scrollOffset / adapter.maxScrollOffset).clamp(0.0, 1.0);
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(MonthFastScrollBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
    if (_dragFraction != null &&
        oldWidget.visibleIndex != widget.visibleIndex) {
      HapticFeedback.selectionClick();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (_grabOffset != null) return;
    setState(() => _shown = _adapter.maxScrollOffset > 0);
    _timer?.cancel();
    if (_shown) {
      _timer = Timer(
        const Duration(milliseconds: MiuixScrollBarDefaults.fadeDelayMillis),
        () => setState(() => _shown = false),
      );
    }
  }

  void _hold(DragDownDetails details) {
    _timer?.cancel();
    _quickTap = true;
    _grabOffset = details.localPosition.dy;
    widget.onScrubbing(true);
    // Preview a stationary hold as well, without flashing on a quick tap.
    _timer = Timer(const Duration(milliseconds: 280), () {
      _quickTap = false;
      if (_dragFraction == null) setState(() => _dragFraction = _fraction);
    });
    // Catch a moving thumb without letting the previous fling or an
    // in-flight anchor correction move the list out from under the finger.
    final position = widget.controller.position;
    if (position.isScrollingNotifier.value) position.jumpTo(position.pixels);
  }

  void _scrub(Offset pointer) {
    if (_grabOffset == null) return;
    // The collapsing title can move the track during a single gesture.
    final track = context.findRenderObject()! as RenderBox;
    final travel = track.size.height - _height;
    if (travel <= 0) return;
    final y = track.globalToLocal(pointer).dy - _grabOffset!;
    final next = (y / travel).clamp(0.0, 1.0);
    if (_dragFraction != next) setState(() => _dragFraction = next);
    final adapter = _adapter;
    final target = next * adapter.maxScrollOffset;
    if (target != adapter.scrollOffset) adapter.scrollTo(target);
  }

  void _release() {
    widget.onScrubbing(false);
    _grabOffset = null;
    _dragFraction = null;
    _onScroll();
  }

  Future<void> _openIndex() async {
    final months = widget.months;
    final index = _index;
    if (months.length == 1) {
      widget.onJumpToIndex(0);
      return;
    }
    final track = context.findRenderObject()! as RenderBox;
    final y = track.localToGlobal(Offset(0, track.size.height * _fraction)).dy;
    final alignment = Alignment(
      1,
      (y / MediaQuery.sizeOf(context).height * 2 - 1).clamp(-1, 1),
    );
    final chosen = await showDialog<int>(
      context: context,
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: .12),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(16),
        child: Align(
          alignment: alignment,
          child: _MonthIndex(months: months, selected: index),
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    // The ledger can refresh behind the picker.
    final target = widget.months.indexOf(months[chosen]);
    if (target >= 0) widget.onJumpToIndex(target);
  }

  @override
  Widget build(BuildContext context) {
    final index = _index;
    final last = widget.months.length - 1;
    final fraction = _dragFraction ?? _fraction;
    final dragging = _dragFraction != null;
    final label = _label(widget.months[index]);
    final day = widget.visibleDay;
    final preview = day == null ? label : '$label$day日';
    final reduced = MediaQuery.disableAnimationsOf(context);
    final colors = Theme.of(context).colorScheme;
    final solid = MediaQuery.highContrastOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (dragging)
          Positioned.fill(
            // Keep the date clear of both the finger and the amounts.
            right: (MediaQuery.sizeOf(context).width * .31).clamp(48.0, 180.0),
            left: 12,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Align(
                  alignment: Alignment(1, fraction * 2 - 1),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: GlassSurface(
                      preset: GlassSurfacePreset.floating,
                      fillColor: colors.inverseSurface.withValues(alpha: .84),
                      showHighlights: false,
                      borderRadius: BorderRadius.circular(26),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Text(
                        preview,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: solid
                                  ? colors.onSurface
                                  : colors.onInverseSurface,
                            ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment(1, fraction * 2 - 1),
          child: Semantics(
            container: true,
            label: '跳转月份',
            value: label,
            onTap: _openIndex,
            onIncrease: index < last
                ? () => widget.onJumpToIndex(index + 1)
                : null,
            increasedValue: index < last
                ? _label(widget.months[index + 1])
                : null,
            onDecrease: index > 0
                ? () => widget.onJumpToIndex(index - 1)
                : null,
            decreasedValue: index > 0 ? _label(widget.months[index - 1]) : null,
            child: IgnorePointer(
              ignoring: !_shown,
              child: GestureDetector(
                key: MonthFastScrollBar.handleKey,
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {
                  if (_quickTap) _openIndex();
                },
                onVerticalDragDown: _hold,
                onVerticalDragStart: (d) => _scrub(d.globalPosition),
                onVerticalDragUpdate: (d) => _scrub(d.globalPosition),
                onVerticalDragCancel: _release,
                onVerticalDragEnd: (_) => _release(),
                child: SizedBox(
                  width: 32,
                  height: _height,
                  child: AnimatedOpacity(
                    opacity: _shown ? 1 : 0,
                    duration: reduced
                        ? Duration.zero
                        : Duration(milliseconds: _shown ? 90 : 220),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _Grip(active: dragging),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Grip extends StatelessWidget {
  const _Grip({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    final ink = active ? colors.onPrimary : colors.surface;
    final line = Container(
      width: active ? 10 : 6,
      height: 1.5,
      decoration: BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.circular(1),
      ),
    );
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(
              milliseconds: MiuixScrollBarDefaults.dragAnimationDurationMillis,
            ),
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.only(right: 3),
      width: active ? 22 : 11,
      height: active ? 50 : 40,
      decoration: BoxDecoration(
        color: active
            ? colors.primary
            : colors.onSurface.withValues(alpha: contrast ? .72 : .38),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [line, const SizedBox(height: 3), line],
      ),
    );
  }
}

/// Tapping the handle navigates within the current results. It never changes
/// the date filter. A year heading reveals its first available month.
class _MonthIndex extends StatefulWidget {
  const _MonthIndex({required this.months, required this.selected});

  final List<DateTime?> months;
  final int selected;

  @override
  State<_MonthIndex> createState() => _MonthIndexState();
}

class _MonthIndexState extends State<_MonthIndex> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final selected = _current.currentContext;
      if (selected != null) Scrollable.ensureVisible(selected, alignment: .5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context);
    final cell = math.max(50.0, scale.scale(16) * 2.4 + 12);
    final groups = <int?, List<int>>{};
    for (final (i, date) in widget.months.indexed) {
      (groups[date?.year] ??= []).add(i);
    }

    Widget entry(int index, {bool heading = false}) {
      final month = widget.months[index];
      final selected = !heading && widget.selected == index;
      final title = month == null
          ? _label(null)
          : heading
          ? '${month.year}年'
          : '${month.month}月';
      final label = Text(
        title,
        semanticsLabel: heading ? title : _label(month),
        style: theme.textTheme.titleMedium?.copyWith(
          fontSize: heading ? 18 : 16,
          fontWeight: heading || selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? colors.onPrimary : colors.onSurface,
        ),
      );
      return Semantics(
        key: selected ? _current : null,
        selected: heading ? null : selected,
        button: true,
        child: HyperPress(
          onTap: () => Navigator.pop(context, index),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: heading || month == null ? double.infinity : cell,
            constraints: const BoxConstraints(minHeight: 48),
            alignment: heading ? Alignment.centerLeft : Alignment.center,
            padding: EdgeInsets.symmetric(
              horizontal: heading ? 10 : 0,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: selected ? colors.primary : null,
              borderRadius: BorderRadius.circular(24),
            ),
            child: heading
                ? Row(
                    children: [
                      Flexible(child: label),
                      const SizedBox(width: 4),
                      HyperIcon(
                        Icons.chevron_right,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  )
                : label,
          ),
        ),
      );
    }

    return GlassSurface(
      preset: GlassSurfacePreset.sheet,
      borderRadius: BorderRadius.circular(28),
      showHighlights: false,
      child: SizedBox(
        width: 4 * cell + 36,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final group in groups.entries) ...[
                if (group.key != null) entry(group.value.first, heading: true),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [for (final index in group.value) entry(index)],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
