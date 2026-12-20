import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

const monthFastScrollBarWidth = 32.0;
// The list stops 4dp before the rail's leading edge. Together with the sheet's
// own 16dp trailing padding, reserving half the rail plus 4dp keeps the rail
// distinct without repeating its entire width as empty page margin.
const monthFastScrollBarListRightInset = monthFastScrollBarWidth / 2 + 4;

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

class MonthFastScrollLayout extends StatelessWidget {
  final Widget child;
  final List<MonthScrollItem> items;
  final void Function(int index) onJumpToIndex;
  final ValueListenable<int>? visibleIndex;
  final double scrollBarWidth;
  final double rightInset;
  final double bottomInset;
  final double? listRightInset;
  final Color labelBackgroundColor;

  const MonthFastScrollLayout({
    super.key,
    required this.child,
    required this.items,
    required this.onJumpToIndex,
    this.visibleIndex,
    this.scrollBarWidth = monthFastScrollBarWidth,
    this.rightInset = 0,
    required this.bottomInset,
    this.listRightInset,
    this.labelBackgroundColor = Colors.transparent,
  });

  @override
  Widget build(BuildContext context) {
    if (items.length <= 1) return child;

    final effectiveListRightInset = listRightInset ?? scrollBarWidth / 2;
    Widget bar(int? index) => MonthFastScrollBar(
      items: items,
      visibleIndex: index,
      onJumpToIndex: onJumpToIndex,
      width: scrollBarWidth,
      labelBackgroundColor: labelBackgroundColor,
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(right: effectiveListRightInset),
            child: child,
          ),
        ),
        Positioned(
          top: 0,
          right: rightInset,
          bottom: bottomInset,
          child: visibleIndex == null
              ? bar(null)
              : ValueListenableBuilder<int>(
                  valueListenable: visibleIndex!,
                  builder: (_, value, _) => bar(value),
                ),
        ),
      ],
    );
  }
}

/// A sleek fast scroll bar that displays month indicators on the right edge.
/// Shows a bubble with year/month when dragging, and jumps to that position on release.
class MonthFastScrollBar extends StatefulWidget {
  final List<MonthScrollItem> items;
  final void Function(int index) onJumpToIndex;
  final double width;
  final int? visibleIndex;
  final Color labelBackgroundColor;

  const MonthFastScrollBar({
    super.key,
    required this.items,
    required this.onJumpToIndex,
    this.visibleIndex,
    this.width = 32,
    this.labelBackgroundColor = Colors.transparent,
  });

  @override
  State<MonthFastScrollBar> createState() => _MonthFastScrollBarState();
}

class _MonthFastScrollBarState extends State<MonthFastScrollBar> {
  bool _isDragging = false;
  int _hoveredIndex = 0;
  int _lastJumpedIndex = -1;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);

    if (widget.items.isEmpty) return const SizedBox.shrink();

    final index =
        (_isDragging ? _hoveredIndex : widget.visibleIndex ?? _hoveredIndex)
            .clamp(0, widget.items.length - 1);
    String name(int i) => '${widget.items[i].year}年${widget.items[i].month}月';
    void jump(int i) {
      setState(() => _hoveredIndex = i);
      widget.onJumpToIndex(i);
    }

    // Restrict both pointer and accessibility bounds to the track. The
    // blank space above and below a short rail must not trigger a jump.
    return Center(
      widthFactor: 1,
      child: SizedBox(
        height: widget.items.length * _monthSlot,
        child: Semantics(
          container: true,
          label: '跳转月份',
          value: name(index),
          onIncrease: index < widget.items.length - 1
              ? () => jump(index + 1)
              : null,
          increasedValue: index < widget.items.length - 1
              ? name(index + 1)
              : null,
          onDecrease: index > 0 ? () => jump(index - 1) : null,
          decreasedValue: index > 0 ? name(index - 1) : null,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                excludeFromSemantics: true,
                onVerticalDragStart: (details) {
                  _startDrag(details.localPosition.dy);
                },
                onVerticalDragUpdate: (details) {
                  _updateDrag(details.localPosition.dy);
                },
                onVerticalDragCancel: _endDrag,
                onTapCancel: _endDrag,
                onVerticalDragEnd: (details) {
                  _endDrag();
                },
                onTapDown: (details) {
                  _startDrag(details.localPosition.dy);
                },
                onTapUp: (details) {
                  _endDrag();
                },
                child: Container(
                  width: widget.width,
                  height: double.infinity,
                  color: Colors.transparent,
                  child: CustomPaint(
                    painter: _ScrollBarPainter(
                      items: widget.items,
                      hoveredIndex: _isDragging ? _hoveredIndex : -1,
                      visibleIndex: index,
                      colorScheme: colorScheme,
                      labelBackgroundColor: widget.labelBackgroundColor,
                      textScaler: textScaler,
                    ),
                  ),
                ),
              ),
              // The bubble indicator (only visible when dragging)
              if (_isDragging)
                Positioned(
                  right: widget.width + 8,
                  top: 0,
                  bottom: 0,
                  child: Align(
                    alignment: Alignment(
                      1,
                      2 * (_hoveredIndex + .5) / widget.items.length - 1,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _buildBubble(colorScheme),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBubble(ColorScheme colorScheme) {
    if (widget.items.isEmpty || _hoveredIndex >= widget.items.length) {
      return const SizedBox.shrink();
    }

    final item = widget.items[_hoveredIndex];

    return MiuixGlassPanel(
      shape: const MiuixGlassShape(cornerRadius: 20),
      fill: AppGlassTokens.sheetFillFor(context),
      stroke: MiuixGlassStrokes.small(AppPalette.isDark(context)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${item.year}年',
              style: TextStyle(
                fontSize: 12,
                color: AppPalette.textSecondaryFor(context),
              ),
            ),
            Text(
              '${item.month}月',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppPalette.amountFor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _startDrag(double localY) {
    final index = _calculateIndex(localY);
    setState(() {
      _isDragging = true;
      _hoveredIndex = index;
    });
    // Jump immediately on start
    if (index != _lastJumpedIndex) {
      _lastJumpedIndex = index;
      widget.onJumpToIndex(index);
    }
  }

  void _updateDrag(double localY) {
    final index = _calculateIndex(localY);
    setState(() {
      _hoveredIndex = index;
    });
    // Jump in real-time while dragging
    if (index != _lastJumpedIndex) {
      _lastJumpedIndex = index;
      widget.onJumpToIndex(index);
    }
  }

  void _endDrag() {
    setState(() {
      _isDragging = false;
      _lastJumpedIndex = -1; // Reset for next drag session
    });
  }

  int _calculateIndex(double localY) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || box.size.height <= 0) return 0;

    final track = _monthTrack(box.size, widget.items.length);
    for (final band in _yearBands(widget.items, track.height)) {
      if (localY < band.end) return band.indexAt(localY);
    }
    return widget.items.length - 1;
  }
}

/// Data item for the scroll bar
class MonthScrollItem {
  final int year;
  final int month;

  const MonthScrollItem({required this.year, required this.month});
}

const _monthSlot = 38.0;

/// Custom painter for drawing the scroll bar rail
/// Painting and hit testing share the same slots, including the first and
/// last months when most of the rail is empty.
Rect _monthTrack(Size size, int count) => Rect.fromCenter(
  center: size.center(Offset.zero),
  width: math.max(1.0, size.width - 4),
  height: math.min(size.height, count * _monthSlot),
);

/// 跨年且高度不足以逐格标年份时，各年在首月上方共享一个年份位置。
/// 绘制和点按使用同一分组，短年份也至少留得下一行月份。
class _YearBand {
  const _YearBand(this.first, this.limit, this.top, this.step, this.grouped);

  final int first;
  final int limit;
  final double top;
  final double step;
  final bool grouped;
  static const double heading = 12;
  static const double inset = 6;
  static const double extra = heading + inset * 2;

  double get start => top + (grouped ? heading + inset : 0);
  double get end => top + (limit - first) * step + (grouped ? extra : 0);
  double center(int index) => start + (index - first + .5) * step;
  int indexAt(double y) =>
      (first + ((y - start) / step).floor()).clamp(first, limit - 1);
}

Iterable<_YearBand> _yearBands(
  List<MonthScrollItem> items,
  double height,
) sync* {
  final step = height / items.length;
  if (step < 28 && items.first.year != items.last.year) {
    final boundaries = [
      0,
      for (var i = 1; i < items.length; i++)
        if (items[i].year != items[i - 1].year) i,
      items.length,
    ];
    final remaining = height - _YearBand.extra * (boundaries.length - 1);
    if (remaining >= height * .4) {
      final slot = remaining / items.length;
      var top = 0.0;
      for (var i = 1; i < boundaries.length; i++) {
        final band = _YearBand(
          boundaries[i - 1],
          boundaries[i],
          top,
          slot,
          true,
        );
        yield band;
        top = band.end;
      }
      return;
    }
  }
  yield _YearBand(0, items.length, 0, step, false);
}

class _ScrollBarPainter extends CustomPainter {
  final List<MonthScrollItem> items;
  final int hoveredIndex;
  final int visibleIndex;
  final ColorScheme colorScheme;
  final Color labelBackgroundColor;
  final TextScaler textScaler;

  _ScrollBarPainter({
    required this.items,
    required this.hoveredIndex,
    required this.visibleIndex,
    required this.colorScheme,
    required this.labelBackgroundColor,
    required this.textScaler,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (items.isEmpty) return;

    if (size.isEmpty) return;
    final track = _monthTrack(size, items.length);
    final x = track.center.dx;
    final fill = labelBackgroundColor.a > 0
        ? labelBackgroundColor
        : colorScheme.surfaceContainerLow.withValues(alpha: .88);
    canvas.drawRRect(
      RRect.fromRectAndRadius(track, const Radius.circular(16)),
      Paint()..color = fill,
    );
    final active = hoveredIndex >= 0 ? hoveredIndex : visibleIndex;
    void label(
      String text,
      double y,
      double fontSize,
      Color color,
      double maxHeight,
    ) {
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: AppTypography.numberFamily,
            fontSize: fontSize,
            height: 1.1,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      final fit = math.min(
        1.0,
        math.min((track.width - 3) / p.width, maxHeight / p.height),
      );
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(fit);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
      p.dispose();
    }

    for (final band in _yearBands(items, track.height)) {
      final step = band.step;
      final stride = (16 / step).ceil();
      if (band.grouped) {
        label(
          '${items[band.first].year}',
          track.top + band.top + _YearBand.heading / 2 + 1,
          8,
          colorScheme.onSurfaceVariant,
          10,
        );
      }
      for (var i = band.first; i < band.limit; i++) {
        final item = items[i];
        final year = i == 0 || item.year != items[i - 1].year;
        final inset = math.min(9.0, track.height / 2);
        final y = (track.top + band.center(i)).clamp(
          track.top + inset,
          track.bottom - inset,
        );
        final hovered = i == hoveredIndex;
        final nearActive =
            active >= band.first &&
            active < band.limit &&
            (i - active).abs() < stride;
        if (i != active && ((i - band.first) % stride != 0 || nearActive)) {
          continue;
        }
        if (hovered) {
          canvas.drawCircle(
            Offset(x, y),
            math.min(12, math.max(8, step / 2)),
            Paint()..color = colorScheme.primary,
          );
        }
        final withYear = year && step >= 28 && !hovered;
        if (withYear) {
          label('${item.year}', y - 6, 8, colorScheme.onSurfaceVariant, 10);
        }
        label(
          '${item.month}',
          withYear ? y + 6 : y,
          hovered ? 13 : 12,
          hovered
              ? colorScheme.onPrimary
              : i == visibleIndex
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
          math.min(step * stride, band.grouped ? 16 : 18),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ScrollBarPainter oldDelegate) {
    return oldDelegate.colorScheme != colorScheme ||
        oldDelegate.hoveredIndex != hoveredIndex ||
        oldDelegate.visibleIndex != visibleIndex ||
        oldDelegate.items != items ||
        oldDelegate.labelBackgroundColor != labelBackgroundColor ||
        oldDelegate.textScaler != textScaler;
  }
}
