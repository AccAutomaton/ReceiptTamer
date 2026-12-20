import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';

import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_press.dart';
import '../ledger_mark.dart';
import 'merchant_name.dart';

enum LedgerRelationTone { neutral, linked, action }

const ledgerMonthFadeSafeTop = 14.0;
const ledgerMonthSheetRadius = 28.0;

/// Clips a ledger scroll viewport to the same rounded top edge as its pinned
/// month sheet.
///
/// A pinned sliver header is transparent outside its rounded corners. Without
/// this viewport clip, rows scrolling behind that header can show through the
/// corner cut-outs as square paper patches. Clipping the scrolling content —
/// instead of painting a solid guard over it — keeps the page background
/// genuinely continuous around the sheet.
class LedgerViewportClip extends StatelessWidget {
  final Widget child;
  final double horizontalInset;
  final double topRadius;

  const LedgerViewportClip({
    super.key,
    required this.child,
    this.horizontalInset = 16,
    this.topRadius = ledgerMonthSheetRadius,
  });

  @override
  Widget build(BuildContext context) {
    return ClipPath(
      clipper: _LedgerViewportClipper(
        horizontalInset: horizontalInset,
        topRadius: topRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _LedgerViewportClipper extends CustomClipper<Path> {
  final double horizontalInset;
  final double topRadius;

  const _LedgerViewportClipper({
    required this.horizontalInset,
    required this.topRadius,
  });

  @override
  Path getClip(Size size) {
    final inset = horizontalInset.clamp(0, size.width / 2).toDouble();
    final radius = Radius.circular(topRadius);
    final roundedTop = RRect.fromRectAndCorners(
      Rect.fromLTRB(inset, 0, size.width - inset, size.height),
      topLeft: radius,
      topRight: radius,
    );
    final fullWidthStart = topRadius.clamp(0, size.height).toDouble();

    return Path()
      ..addRRect(roundedTop)
      // Only the two corner cut-outs need masking. Restore the full viewport
      // below the radius so empty states and edge-originated drag gestures are
      // never constrained by the ledger sheet's horizontal inset.
      ..addRect(Rect.fromLTRB(0, fullWidthStart, size.width, size.height));
  }

  @override
  bool shouldReclip(covariant _LedgerViewportClipper oldClipper) {
    return oldClipper.horizontalInset != horizontalInset ||
        oldClipper.topRadius != topRadius;
  }
}

class LedgerFilterStrip extends StatelessWidget {
  final List<LedgerFilterChip> children;
  final VoidCallback? onMore;
  final bool externalMenu;

  const LedgerFilterStrip({
    super.key,
    required this.children,
    this.onMore,
    this.externalMenu = false,
  });

  Widget _layout(BuildContext context, BoxConstraints box) {
    // Keep complete counts and the active filter visible. A clipped number
    // at a scroll edge can look like a different, valid count.
    final widths = [for (final item in children) item.naturalWidth(context)];
    final total = widths.fold<double>(0, (a, b) => a + b);
    if (total <= box.maxWidth) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: children,
      );
    }
    final compact = [for (final item in children) item._compact()];
    final sizes = [for (final item in compact) item.naturalWidth(context)];
    if (sizes.fold<double>(0, (a, b) => a + b) <= box.maxWidth) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: compact,
      );
    }
    if (onMore == null) return Wrap(children: compact);
    final active = compact.indexWhere((item) => item.selected);
    final first = active < 0 ? 0 : active;
    final visible = {first};
    final menuWidth = externalMenu ? 0.0 : 48.0;
    var width = sizes[first] + menuWidth;
    for (final i in Iterable<int>.generate(compact.length)) {
      if (i != first && width + sizes[i] <= box.maxWidth) {
        width += sizes[i];
        visible.add(i);
      }
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final i in Iterable<int>.generate(compact.length))
          if (visible.contains(i))
            if (sizes[i] > box.maxWidth - menuWidth)
              Expanded(child: compact[i])
            else
              compact[i],
        if (!externalMenu)
          LedgerFilterChip(
            label: '',
            semanticLabel: '更多筛选',
            icon: Icons.more_horiz,
            compact: true,
            onPressed: onMore,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppPalette.isDark(context);
    return MiuixGlassPanel(
      shape: const MiuixGlassShape(cornerRadius: 999),
      alpha: MediaQuery.highContrastOf(context) ? 1 : .74,
      shadow: null,
      fill: AppEntityTokens.fillFor(context),
      stroke: MiuixGlassStrokes.small(dark),
      shading: false,
      child: LayoutBuilder(builder: _layout),
    );
  }
}

class LedgerFilterChip extends StatelessWidget {
  final String label;
  final String? semanticLabel;
  final IconData? icon;
  final bool selected;
  final bool compact;
  // A bounded label such as a date interval must show both endpoints.
  final bool fitLabel;
  final VoidCallback? onPressed;

  const LedgerFilterChip({
    super.key,
    required this.label,
    required this.onPressed,
    this.semanticLabel,
    this.icon,
    this.selected = false,
    this.compact = false,
    this.fitLabel = false,
  });

  LedgerFilterChip _compact() => LedgerFilterChip(
    key: key,
    label: label,
    semanticLabel: semanticLabel,
    icon: icon,
    selected: selected,
    compact: true,
    fitLabel: fitLabel,
    onPressed: onPressed,
  );

  TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.labelMedium?.copyWith(
        fontSize: 13,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      );

  double naturalWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _style(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final textWidth = painter.width.ceilToDouble();
    painter.dispose();
    final iconWidth = icon == null
        ? 0
        : (icon == Icons.close || icon == Icons.close_rounded)
        ? 19
        : 21;
    final width = textWidth + iconWidth + (compact ? 16 : 26);
    return width < 48 ? 48 : width;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final solid = MediaQuery.highContrastOf(context);
    final foreground = onPressed == null
        ? scheme.onSurfaceVariant.withValues(alpha: .55)
        : selected
        ? (solid ? scheme.onPrimary : scheme.primary)
        : scheme.onSurface;
    final delete = icon == Icons.close || icon == Icons.close_rounded;
    final text = Text(
      label,
      maxLines: 1,
      overflow: fitLabel ? TextOverflow.visible : TextOverflow.ellipsis,
      style: _style(context)?.copyWith(color: foreground),
    );
    return Semantics(
      label: semanticLabel ?? label,
      button: true,
      selected: selected,
      enabled: onPressed != null,
      onTap: onPressed,
      excludeSemantics: true,
      child: HyperPress(
        borderRadius: BorderRadius.circular(99),
        scale: .95,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            widthFactor: 1,
            child: AnimatedContainer(
              key: ValueKey(compact),
              duration: AppMotion.adaptive(context, AppMotion.standard),
              curve: AppMotion.curve,
              constraints: const BoxConstraints(minHeight: 40),
              margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 5 : 10,
                vertical: 6,
              ),
              decoration: ShapeDecoration(
                color: selected
                    ? solid
                          ? scheme.primary
                          : scheme.primary.withValues(alpha: .125)
                    : Colors.transparent,
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null && !delete) ...[
                    HyperIcon(
                      icon,
                      size: label.isEmpty ? 20 : 17,
                      color: foreground,
                    ),
                    if (label.isNotEmpty) const SizedBox(width: 4),
                  ],
                  if (label.isNotEmpty)
                    Flexible(
                      child: fitLabel
                          ? FittedBox(fit: BoxFit.scaleDown, child: text)
                          : text,
                    ),
                  if (delete) ...[
                    const SizedBox(width: 5),
                    MiuixIcon(
                      vector: MiuixIcons.os4.close,
                      size: 14,
                      tint: foreground,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LedgerMonthSheet extends StatelessWidget {
  final String monthLabel;
  final String summary;
  final String totalLabel;
  final String totalAmount;
  final List<Widget> entries;

  const LedgerMonthSheet({
    super.key,
    required this.monthLabel,
    required this.summary,
    required this.totalLabel,
    required this.totalAmount,
    required this.entries,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = AppEntityTokens.borderFor(context);
    final radius = const BorderRadius.all(
      Radius.circular(ledgerMonthSheetRadius),
    );

    return _LedgerSheetSegment(
      borderRadius: radius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _LedgerMonthHeader(
            monthLabel: monthLabel,
            summary: summary,
            totalLabel: totalLabel,
            totalAmount: totalAmount,
          ),
          for (var index = 0; index < entries.length; index++) ...[
            if (index > 0)
              HyperDivider(
                height: 1,
                thickness: 0.5,
                indent: 68,
                endIndent: 16,
                color: borderColor,
              ),
            entries[index],
          ],
        ],
      ),
    );
  }
}

/// A calendar month rendered as one bounded sliver group.
///
/// Keeping the persistent header and its rows in the same
/// [SliverMainAxisGroup] makes the header sticky only while that month's rows
/// are still visible. The next month then replaces it instead of allowing a
/// detached header to float over unrelated data.
class LedgerMonthSheetSliver extends StatelessWidget {
  static const headerSurfaceKey = ValueKey<String>(
    'ledger-month-sheet-header-surface',
  );
  static const entriesSurfaceKey = ValueKey<String>(
    'ledger-month-sheet-entries-surface',
  );

  final String monthLabel;
  final String summary;
  final String totalLabel;
  final String totalAmount;
  final Key? rowsKey;
  final int entryCount;
  final IndexedWidgetBuilder entryBuilder;
  final EdgeInsetsGeometry padding;
  final double bottomClearance;

  const LedgerMonthSheetSliver({
    super.key,
    required this.monthLabel,
    required this.summary,
    required this.totalLabel,
    required this.totalAmount,
    required this.entryCount,
    required this.entryBuilder,
    this.rowsKey,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 14),
    this.bottomClearance = 0,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedPadding = padding.resolve(Directionality.of(context));

    final scaler = MediaQuery.textScalerOf(context);
    // Only a resize or new input can change the month structure. A scroll
    // updates the sliver constraints for every month, including offscreen ones.
    (double, double)? lastSize;
    Widget? sheet;
    return SliverLayoutBuilder(
      builder: (_, constraints) {
        final size = (
          constraints.crossAxisExtent,
          constraints.viewportMainAxisExtent,
        );
        if (size == lastSize) return sheet!;
        lastSize = size;
        final sheetWidth =
            (constraints.crossAxisExtent - resolvedPadding.horizontal)
                .clamp(0.0, double.infinity)
                .toDouble();

        // A stacked month summary can occupy a whole compact viewport once
        // the keyboard or a floating selection bar takes its share. Let it
        // scroll away when keeping it pinned would leave less room for rows.
        final visibleHeight =
            constraints.viewportMainAxisExtent - bottomClearance;
        final compact = visibleHeight < 235;
        final extent = compact
            ? (sheetWidth >= 358 ? 44.0 : 60.0)
            : _headerExtent(scaler, sheetWidth);
        return sheet = SliverPadding(
          padding: resolvedPadding,
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverPersistentHeader(
                pinned: !compact && extent * 2 <= visibleHeight,
                delegate: _LedgerMonthHeaderDelegate(
                  extent: extent,
                  compact: compact,
                  monthLabel: monthLabel,
                  summary: summary,
                  totalLabel: totalLabel,
                  totalAmount: totalAmount,
                ),
              ),
              _LedgerMonthEntries(
                rowsKey: rowsKey,
                entryCount: entryCount,
                entryBuilder: entryBuilder,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Returns the fixed extent needed by a sticky month header at the active text
/// scale. The regular and stacked calculations mirror [_LedgerMonthHeader]'s
/// typography and spacing so accessibility text never overflows the sliver.
bool _stackMonth(double availableWidth, TextScaler scaler) =>
    availableWidth < 13 * scaler.scale(14) || scaler.scale(14) >= 24;

double ledgerMonthHeaderExtent(BuildContext context, {double? sheetWidth}) =>
    _headerExtent(
      MediaQuery.textScalerOf(context),
      sheetWidth ?? MediaQuery.sizeOf(context).width - 32,
    );

double _headerExtent(TextScaler scaler, double sheetWidth) {
  // Text boxes with explicit line heights can still differ by a few logical
  // pixels across bundled serif fallback/rasterizer combinations. Keep that
  // variance below the copy so the top and bottom fade bands stay clear.
  const fontMetricSafety = 4.0;
  // Use a representative body size instead of scale(1). The app's additive
  // one-pixel type step would make scale(1) report 2 at the default platform
  // scale and almost double the sticky-header extent.
  final scale = scaler.scale(14) / 14;
  // Match the inner width used by the header after its start/end padding.
  final usesStackedLayout = _stackMonth(sheetWidth - 31, scaler);

  if (usesStackedLayout) {
    // 两行各放一对字段。按实际字号计算两个大字行的高度，兼容非线性缩放。
    return (scaler.scale(18) * 1.3 +
            scaler.scale(20) * 1.15 +
            6 +
            ledgerMonthFadeSafeTop * 2 +
            fontMetricSafety)
        .ceilToDouble();
  }
  return (40 * scale + 6 + ledgerMonthFadeSafeTop * 2 + fontMetricSafety)
      .clamp(74, double.infinity)
      .ceilToDouble();
}

class _LedgerMonthHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double extent;
  final String monthLabel;
  final String summary;
  final String totalLabel;
  final String totalAmount;

  final bool compact;
  const _LedgerMonthHeaderDelegate({
    required this.extent,
    required this.compact,
    required this.monthLabel,
    required this.summary,
    required this.totalLabel,
    required this.totalAmount,
  });

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox.expand(
      child: RepaintBoundary(
        child: _LedgerSheetSegment(
          key: LedgerMonthSheetSliver.headerSurfaceKey,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(ledgerMonthSheetRadius),
            topRight: Radius.circular(ledgerMonthSheetRadius),
          ),
          child: _LedgerMonthHeader(
            monthLabel: monthLabel,
            summary: summary,
            totalLabel: totalLabel,
            totalAmount: totalAmount,
            fadeSafeTop: true,
            compact: compact,
            singleLine: compact && extent < 60,
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _LedgerMonthHeaderDelegate oldDelegate) {
    return oldDelegate.extent != extent ||
        oldDelegate.compact != compact ||
        oldDelegate.monthLabel != monthLabel ||
        oldDelegate.summary != summary ||
        oldDelegate.totalLabel != totalLabel ||
        oldDelegate.totalAmount != totalAmount;
  }
}

class _LedgerMonthEntries extends StatelessWidget {
  final Key? rowsKey;
  final int entryCount;
  final IndexedWidgetBuilder entryBuilder;

  const _LedgerMonthEntries({
    required this.rowsKey,
    required this.entryCount,
    required this.entryBuilder,
  });

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.vertical(
      bottom: Radius.circular(ledgerMonthSheetRadius),
    );
    final borderColor = AppEntityTokens.borderFor(context);
    // A single background avoids seams between fractional-height rows. Only
    // the final row needs clipping for pressed and selected backgrounds.
    return DecoratedSliver(
      key: LedgerMonthSheetSliver.entriesSurfaceKey,
      decoration: BoxDecoration(
        color: AppEntityTokens.fillFor(context),
        borderRadius: radius,
      ),
      sliver: SliverList.builder(
        key: rowsKey,
        itemCount: entryCount,
        addSemanticIndexes: false,
        itemBuilder: (context, index) {
          Widget row = entryBuilder(context, index);
          if (index > 0) {
            row = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HyperDivider(
                  height: 1,
                  thickness: 0.5,
                  indent: 68,
                  endIndent: 16,
                  color: borderColor,
                ),
                row,
              ],
            );
          }
          return index == entryCount - 1
              ? ClipRRect(borderRadius: radius, child: row)
              : row;
        },
      ),
    );
  }
}

class _LedgerMonthHeader extends StatelessWidget {
  final String monthLabel;
  final String summary;
  final String totalLabel;
  final String totalAmount;
  final bool fadeSafeTop;
  final bool compact;
  final bool singleLine;

  const _LedgerMonthHeader({
    required this.monthLabel,
    required this.summary,
    required this.totalLabel,
    required this.totalAmount,
    this.fadeSafeTop = false,
    this.singleLine = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);

    final month = Text(
      monthLabel,
      maxLines: 1,
      softWrap: false,

      style: theme.textTheme.titleMedium?.copyWith(
        fontSize: 18,
        height: 1.3,
        fontWeight: FontWeight.w500,
      ),
    );
    final caption = Text(
      summary,
      maxLines: 1,
      softWrap: false,

      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: 11,
        height: 1.45,
        color: AppPalette.textSecondaryFor(context),
      ),
    );
    final label = Text(
      totalLabel,
      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: 11,
        height: 1.4,
        color: AppPalette.textSecondaryFor(context),
      ),
    );
    final amount = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        totalAmount,
        maxLines: 1,
        softWrap: false,
        style: theme.textTheme.titleLarge?.copyWith(
          fontSize: 20,
          height: 1.15,
          fontWeight: FontWeight.w500,
          color: AppPalette.amountFor(context),
          fontFeatures: AppTypography.tabularFigures,
        ),
      ),
    );

    return Semantics(
      container: true,
      header: true,
      label: '$monthLabel，$summary，$totalLabel $totalAmount',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 6)
              : fadeSafeTop
              ? const EdgeInsets.fromLTRB(
                  17,
                  ledgerMonthFadeSafeTop,
                  14,
                  ledgerMonthFadeSafeTop,
                )
              : const EdgeInsets.fromLTRB(17, 12, 14, 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: AppEntityTokens.borderFor(context),
                width: 0.5,
              ),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (singleLine) {
                return Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [month, const SizedBox(width: 12), caption],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [label, const SizedBox(width: 8), amount],
                        ),
                      ),
                    ),
                  ],
                );
              }
              if (compact) {
                return Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [month, caption],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [label, amount],
                        ),
                      ),
                    ),
                  ],
                );
              }
              final useStackedLayout = _stackMonth(
                constraints.maxWidth,
                scaler,
              );

              if (useStackedLayout) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.scaleDown,
                            child: month,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * .43,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: caption,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        label,
                        const SizedBox(width: 8),
                        Expanded(child: amount),
                      ],
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [month, const SizedBox(height: 4), caption],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: (constraints.maxWidth - 12) / 2,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [label, const SizedBox(height: 5), amount],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Clip the header and entries to the same outline without boxing each row.
class _LedgerSheetSegment extends StatelessWidget {
  final BorderRadius borderRadius;
  final Widget child;

  const _LedgerSheetSegment({
    super.key,
    required this.borderRadius,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppEntityTokens.fillFor(context),
        borderRadius: borderRadius,
      ),
      child: child,
    );
  }
}

/// A flat ledger entry with a date rail, content, amount and relation state.
class LedgerEntryRow extends StatelessWidget {
  final String day;
  final String dateCaption;
  final String title;
  final String subtitle;
  final String amount;
  final String relationLabel;
  final LedgerRelationTone relationTone;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final Widget? leading;
  final Widget? trailing;
  final LedgerMark mark;
  final bool showMonth;

  const LedgerEntryRow({
    super.key,
    required this.day,
    required this.dateCaption,
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.relationLabel,
    this.relationTone = LedgerRelationTone.neutral,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.leading,
    this.trailing,
    this.mark = LedgerMark.order,
    this.showMonth = false,
  });

  @override
  Widget build(BuildContext context) {
    final date = showMonth
        ? (day.isEmpty ? dateCaption : '$dateCaption$day 日')
        : '$day 日${dateCaption == '日' ? '' : '，$dateCaption'}';
    final theme = Theme.of(context);
    final scale = AppTypography.accessibilityScaleOf(context);
    Widget semantics(Widget child) => Semantics(
      container: true,
      button: onTap != null,
      selected: selected,
      label: '$date，$title，$subtitle，$amount，$relationLabel',
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: child,
    );
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        const actionWidth = 48.0;
        final contentWidth =
            constraints.maxWidth - (trailing == null ? 0 : actionWidth);
        final landscape =
            !showMonth &&
            trailing == null &&
            contentWidth >= 350 &&
            MediaQuery.sizeOf(context).height < 440;
        final stacked = !landscape && contentWidth / scale < 295;
        const titleSize = 16.0;
        const titleHeight = 1.35;
        final rowInset = landscape ? 8.0 : 13.0;
        final lineHeight =
            MediaQuery.textScalerOf(context).scale(titleSize) * titleHeight;
        final identity = MerchantName(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontSize: titleSize,
            fontWeight: FontWeight.w500,
            height: titleHeight,
          ),
        );
        // Long reference numbers use the entire line below the date and status.
        final ownLine = !stacked && !showMonth && subtitle.length > 11;
        final metadata = _buildMetadata(context, showReference: !ownLine);
        final value = FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            amount,
            maxLines: 1,
            softWrap: false,
            style: AppTypography.amount(
              context,
              fontSize: 18,
            ).copyWith(height: 1.2),
          ),
        );
        final state = _buildRelation(context);
        final maxRight = (contentWidth * .32).clamp(74.0, 150.0);
        final body = Padding(
          padding: EdgeInsets.fromLTRB(
            leading == null ? 14 : 5,
            rowInset,
            trailing == null || stacked ? 16 : 0,
            rowInset,
          ),
          child: Row(
            crossAxisAlignment: stacked || landscape
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              leading == null
                  ? LedgerGlyph(mark)
                  : SizedBox(
                      width: 38,
                      height: stacked && trailing != null
                          ? lineHeight.clamp(24.0, double.infinity)
                          : null,
                      child: Center(child: leading!),
                    ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (stacked) ...[
                      if (trailing == null)
                        identity
                      else
                        Padding(
                          padding: const EdgeInsets.only(right: 32),
                          child: identity,
                        ),
                      const SizedBox(height: 6),
                      metadata,
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [value, state],
                      ),
                    ] else ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: identity),
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: maxRight),
                            child: value,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: metadata),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: maxRight),
                            child: state,
                          ),
                        ],
                      ),
                      if (ownLine) Text(subtitle, style: _detailStyle(context)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
        final surface = Material(
          color: selected && (trailing == null || stacked)
              ? AppPalette.selectedFillFor(context)
              : Colors.transparent,
          child: HyperPress(
            onTap: onTap,
            onLongPress: onLongPress,
            child: body,
          ),
        );
        if (trailing == null) return surface;
        final entry = semantics(surface);
        final action = SizedBox.square(dimension: actionWidth, child: trailing);
        if (stacked) {
          // Only the title needs to reserve room for the detail action on a
          // narrow row. Dates, long numbers and amounts can use the full width.
          return Stack(
            children: [
              entry,
              Positioned(
                top: (rowInset + (lineHeight - actionWidth) / 2).clamp(
                  0.0,
                  double.infinity,
                ),
                right: 0,
                child: action,
              ),
            ],
          );
        }
        return ColoredBox(
          color: selected
              ? AppPalette.selectedFillFor(context)
              : Colors.transparent,
          child: Row(
            children: [
              Expanded(child: entry),
              action,
            ],
          ),
        );
      },
    );
    return trailing == null ? semantics(layout) : layout;
  }

  TextStyle _detailStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall!.copyWith(
        color: AppPalette.textSecondaryFor(context),
        height: 1.4,
        fontSize: 12,
      );

  Widget _buildMetadata(BuildContext context, {required bool showReference}) {
    final first = showMonth
        ? [
            Text(dateCaption),
            if (day.isNotEmpty) ...[Text(day), const Text('日')],
          ]
        : [
            Text(day),
            if (dateCaption == '日')
              Text(dateCaption)
            else ...[
              const Text('日 '),
              Text(dateCaption),
            ],
          ];
    return DefaultTextStyle(
      style: _detailStyle(context),
      child: Wrap(
        spacing: 6,
        runSpacing: 1,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: first),
          if (showReference) Text(subtitle),
        ],
      ),
    );
  }

  Widget _buildRelation(BuildContext context) {
    final linked = relationTone == LedgerRelationTone.linked;
    final action = relationTone == LedgerRelationTone.action;
    final dark = AppPalette.isDark(context);
    final color = linked
        ? dark
              ? const Color(0xFF67DFBC)
              : const Color(0xFF07835E)
        : action
        ? AppPalette.actionPrimaryFor(context)
        : AppPalette.textSecondaryFor(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (linked) ...[
          MiuixIcon(vector: MiuixIcons.os4.ok, size: 13, tint: color),
          const SizedBox(width: 3),
        ],
        Flexible(
          child: Text(
            relationLabel,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color,
              height: 1.4,
              fontSize: 12,
            ),
          ),
        ),
      ],
    );
  }
}
