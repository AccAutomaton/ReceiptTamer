import 'dart:math' as math;

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/services/share_handler_service.dart';
import '../../hyper/hyper_canvas.dart';
import '../../hyper/hyper_flow.dart';
import '../../hyper/hyper_press.dart';
import '../../providers/home_overview_provider.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/ledger_list.dart';
import '../../widgets/common/ledger_month_sheet.dart';
import 'receipt_illustration.dart';

/// The app's filing desk: a task directory followed by recent orders.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _openAddSheet(BuildContext context) async {
    final target = await showGlassBottomSheet<String>(
      context: context,
      builder: (context) => GlassBottomSheet(
        key: const ValueKey('glass_add_sheet'),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Text(
                    '新增',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: ShareHandlerService().sharedMediaNotifier,
                builder: (context, items, _) {
                  if (items == null || items.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  final images = items.where((item) => item.isImage).length;
                  final pdfs = items.where((item) => item.isPdf).length;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: GlassActionTile(
                      key: const ValueKey('resume_shared_media'),
                      icon: Icons.move_to_inbox_outlined,
                      color: FeatureIcon.jade,
                      title: '待处理文件',
                      value: '图片 $images · PDF $pdfs',
                      onTap: () => Navigator.pop(context, '/share'),
                    ),
                  );
                },
              ),
              GlassActionTile(
                icon: Icons.receipt_long,
                title: '添加订单',
                value: '订单截图',
                onTap: () => Navigator.pop(context, '/orders/new'),
              ),
              const SizedBox(height: 6),
              GlassActionTile(
                icon: Icons.description,
                color: FeatureIcon.orange,
                title: '添加发票',
                value: '图片或 PDF',
                onTap: () => Navigator.pop(context, '/invoices/new'),
              ),
            ],
          ),
        ),
      ),
    );
    if (context.mounted && target != null) context.push(target);
  }

  Future<void> _refresh(WidgetRef ref) async {
    try {
      ref.invalidate(homeOverviewProvider);
      await ref.read(homeOverviewProvider.future);
    } catch (_) {
      // The watched AsyncValue renders the retry action.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(homeOverviewProvider);
    final short = MediaQuery.sizeOf(context).height < 520;
    return HyperFlow(
      title: '首页',
      mainTab: true,
      pinContent: short,
      background: const HyperCanvas(),
      actions: [
        HyperTool(
          key: const ValueKey('home-add-action'),
          symbol: MiuixIcons.os4.add,
          tooltip: '新增订单或发票',
          onPressed: () => _openAddSheet(context),
          persistent: true,
        ),
        HyperTool(
          key: const ValueKey('home-settings-action'),
          symbol: MiuixIcons.os4.settings,
          tooltip: '设置',
          onPressed: () => context.push('/settings'),
          persistent: true,
        ),
      ],
      onRefresh: () => _refresh(ref),
      content: (context, top) => overview.when(
        skipLoadingOnRefresh: true,
        data: (data) => Padding(
          padding: EdgeInsets.only(top: short ? top : 0),
          child: _HomeScroll(
            overview: data,
            top: short ? 0 : top,
            split: short && MediaQuery.sizeOf(context).width >= 480,
          ),
        ),
        loading: () => _HomeStatus(top: top),
        error: (_, _) => _HomeStatus(
          top: top,
          onRetry: () => ref.invalidate(homeOverviewProvider),
        ),
      ),
    );
  }
}

class _HomeScroll extends StatelessWidget {
  const _HomeScroll({
    required this.overview,
    required this.top,
    required this.split,
  });
  final bool split;
  final HomeOverview overview;
  final double top;

  @override
  Widget build(BuildContext context) {
    final paper = HyperCanvas.paper(context);
    return CustomScrollView(
      key: const ValueKey('home-scroll-view'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(top: split ? 0 : top + 6),
          sliver: SliverList.list(
            children: [
              _Overview(overview: overview, split: split),
              if (split) const SizedBox(height: 8),
              Container(
                key: const ValueKey('home-recent-orders-sheet'),
                padding: EdgeInsets.fromLTRB(
                  0,
                  split ? 0 : 10,
                  0,
                  GlassNavigationBar.scrollClearance(context),
                ),
                decoration: BoxDecoration(
                  color: paper,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(36),
                  ),
                ),
                child: _RecentOrders(items: overview.recentOrders),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.overview, required this.split});
  final bool split;
  final HomeOverview overview;

  @override
  Widget build(BuildContext context) {
    final pending = _PendingOrders(
      key: const ValueKey('home-invoice-assistant-action'),
      count: overview.uninvoicedOrderCount,
      shops: overview.uninvoicedShopCount,
      total: overview.orderCount,
      compact: split,
      onTap: () => context.push('/invoice-assistant'),
    );
    final scale = AppTypography.accessibilityScaleOf(context);
    final stacked =
        !split &&
        (MediaQuery.sizeOf(context).width / scale < 306 ||
            math.max(overview.orderCount, overview.invoiceCount) >= 100000);
    final orders = _Total(
      key: const ValueKey('home-order-stat-column'),
      compact: split,
      stacked: stacked,
      label: '订单总数',
      value: overview.orderCount,
      onTap: () => openFullLedger(context, MainDestination.orders),
    );
    final invoices = _Total(
      key: const ValueKey('home-invoice-stat-column'),
      compact: split,
      stacked: stacked,
      label: '发票总数',
      value: overview.invoiceCount,
      onTap: () => openFullLedger(context, MainDestination.invoices),
    );
    final proof = _ExportTool(
      key: const ValueKey('home-meal-proof-action'),
      compact: split,
      color: FeatureIcon.jade,
      label: '用餐证明导出',
      hint: '选择订单生成 PDF',
      onTap: () => context.push('/export/meal-proof'),
    );
    final invoice = _ExportTool(
      key: const ValueKey('home-invoice-export-action'),
      compact: split,
      color: FeatureIcon.orange,
      label: '发票导出',
      hint: '选择发票生成 PDF',
      onTap: () => context.push('/export/invoice'),
    );

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: split ? 760 : 600),
        child: LayoutBuilder(
          key: const ValueKey('home-directory-card'),
          builder: (context, box) {
            final totals = Row(
              children: [
                Expanded(child: orders),
                Container(
                  width: 1,
                  height: 19,
                  color: Theme.of(context).dividerColor.withValues(alpha: .22),
                ),
                Expanded(child: invoices),
              ],
            );
            final tools = Padding(
              padding: split
                  ? EdgeInsets.zero
                  : const EdgeInsets.symmetric(horizontal: 16),
              child: DecoratedBox(
                key: const ValueKey('home-export-tools'),
                decoration: ShapeDecoration(
                  shape: const MiuixSquircleBorder(cornerRadius: 25),
                  color: AppPalette.isDark(context)
                      ? const Color(0xCC292B30)
                      : const Color(0xDFFFFFFF),
                  shadows: const [
                    BoxShadow(
                      color: Color(0x11234C7F),
                      blurRadius: 22,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: split ? 0 : 5),
                  child: !split && box.maxWidth / scale < 258
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [proof, invoice],
                        )
                      : Row(
                          children: [
                            Expanded(flex: split ? 6 : 5, child: proof),
                            Container(
                              width: 1,
                              height: 28,
                              color: Theme.of(
                                context,
                              ).dividerColor.withValues(alpha: .22),
                            ),
                            Expanded(flex: 5, child: invoice),
                          ],
                        ),
                ),
              ),
            );
            if (split) {
              // Keep both export actions and the recent orders header above the dock.
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(flex: 2, child: pending),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Column(
                        children: [
                          totals,
                          SizedBox(height: 48, child: tools),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: pending,
                ),
                const SizedBox(height: 10),
                totals,
                const SizedBox(height: 18),
                tools,
                const SizedBox(height: 18),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({
    super.key,
    required this.compact,
    required this.stacked,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final int value;
  final bool compact;
  final bool stacked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final secondary = Theme.of(context).colorScheme.onSurfaceVariant;
    final caption = Text(
      label,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
        color: secondary,
        fontSize: compact ? 14 : 16,
      ),
    );
    final number = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$value',
          style: AppTypography.amount(context, fontSize: compact ? 20 : 23),
        ),
        const SizedBox(width: 4),
        MiuixIcon(
          vector: MiuixIcons.os4.chevronForward,
          size: compact ? 12 : 14,
          tint: secondary,
        ),
      ],
    );
    return Semantics(
      label: '$label，$value',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: HyperPress(
        onTap: onTap,
        scale: .96,
        borderRadius: BorderRadius.circular(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: 48,
            maxHeight: compact ? 48 : double.infinity,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: stacked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [caption, number],
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        caption,
                        SizedBox(width: compact ? 6 : 10),
                        number,
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingOrders extends StatelessWidget {
  const _PendingOrders({
    super.key,
    required this.count,
    required this.total,
    required this.shops,
    required this.compact,
    required this.onTap,
  });

  final int count;
  final int total;
  final int shops;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fraction = total == 0 ? 0.0 : (count / total).clamp(0.0, 1.0);
    final hint =
        '已关联 ${math.max(0, total - count)} 笔 · 待关联 ${(fraction * 100).round()}%';
    return Semantics(
      label: '待关联订单，$shops 家店铺，$count 笔订单',
      button: true,
      onTap: onTap,
      hint: hint,
      excludeSemantics: true,
      child: HyperTooltip(
        message: hint,
        // Keep the figures visible while comparing them with the percentage.
        positionDelegate: (anchor) => positionDependentBox(
          size: anchor.overlaySize,
          childSize: anchor.tooltipSize,
          target: anchor.target,
          preferBelow: false,
          verticalOffset: anchor.targetSize.height / 2 - (compact ? 0 : 10),
        ),
        child: HyperPress(
          onTap: onTap,
          borderRadius: BorderRadius.circular(26),
          scale: .98,
          child: Padding(
            padding: compact
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: LayoutBuilder(builder: _buildSummary),
          ),
        ),
      ),
    );
  }

  Widget _buildSummary(BuildContext context, BoxConstraints box) {
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    final titleStyle = compact
        ? theme.textTheme.titleMedium
        : theme.textTheme.titleLarge?.copyWith(fontSize: 21);
    final caption = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('待关联订单', style: titleStyle),
        const SizedBox(width: 4),
        MiuixIcon(
          vector: MiuixIcons.os4.chevronForward,
          key: const ValueKey('home-assistant-action-mark'),
          size: compact ? 13 : 16,
          tint: secondary,
        ),
      ],
    );
    final value = Text(
      '$count',
      style: AppTypography.amount(
        context,
        fontSize: compact ? 40 : 64,
      ).copyWith(height: 1.06, letterSpacing: -1.3),
    );
    final unit = Text('笔', style: titleStyle);
    final storeStyle = theme.textTheme.bodyLarge?.copyWith(
      color: secondary,
      fontSize: compact ? 14 : 17,
      height: 1.3,
    );
    final stores = Text('$shops 家店铺', style: storeStyle);

    final scale = AppTypography.accessibilityScaleOf(context);
    final artSize = compact
        ? (box.maxWidth >= 228 && scale <= 1.3 ? 68.0 : 0.0)
        : (box.maxWidth / 3).clamp(72.0, 136.0);
    final stacked =
        !compact &&
        ((box.maxWidth - artSize - 10) / scale < 180 ||
            count >= 1000 ||
            shops >= 100);
    final amount = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        value,
        Padding(
          padding: EdgeInsets.only(
            left: 4,
            bottom: MediaQuery.textScalerOf(context).scale(compact ? 4 : 9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              unit,
              if (!stacked) ...[
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
                  child: Text('·', style: storeStyle),
                ),
                stores,
              ],
            ],
          ),
        ),
      ],
    );
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(fit: BoxFit.scaleDown, child: caption),
        SizedBox(height: compact ? 4 : 6),
        FittedBox(fit: BoxFit.scaleDown, child: amount),
        if (stacked)
          FittedBox(fit: BoxFit.scaleDown, child: stores)
        else if (!compact)
          const SizedBox(height: 4),
      ],
    );
    return Row(
      children: [
        Expanded(
          child: compact
              ? SizedBox(
                  height: 96,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: text,
                  ),
                )
              : text,
        ),
        if (artSize > 0) ...[
          const SizedBox(width: 10),
          ReceiptIllustration(size: artSize),
        ],
      ],
    );
  }
}

class _ExportTool extends StatelessWidget {
  const _ExportTool({
    super.key,
    required this.compact,
    required this.label,
    required this.hint,
    required this.color,
    required this.onTap,
  });
  final String label;
  final String hint;
  final bool compact;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = DocumentGlyph(color: color);
    final text = Text(label, style: Theme.of(context).textTheme.labelLarge);
    return Semantics(
      button: true,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: HyperTooltip(
        message: hint,
        child: HyperPress(
          borderRadius: BorderRadius.circular(21),
          onTap: onTap,
          scale: .96,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 4,
              vertical: 10,
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final em = MediaQuery.textScalerOf(context).scale(14);
                if (!compact && box.maxWidth < em * 6 + 39) {
                  return Column(
                    children: [icon, const SizedBox(height: 5), text],
                  );
                }
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (compact)
                      SizedBox(
                        width: 24,
                        height: 28,
                        child: FittedBox(child: icon),
                      )
                    else
                      icon,
                    SizedBox(width: compact ? 6 : 9),
                    Flexible(
                      child: compact
                          ? FittedBox(fit: BoxFit.scaleDown, child: text)
                          : text,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentOrders extends StatelessWidget {
  const _RecentOrders({required this.items});

  final List<RecentOrderItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final divider = AppEntityTokens.borderFor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 14, 0),
          child: Row(
            children: [
              Expanded(child: Text('最近订单', style: theme.textTheme.titleLarge)),
              HyperPress(
                key: const ValueKey('home-recent-orders-more'),
                borderRadius: BorderRadius.circular(22),
                scale: .96,
                onTap: () => openFullLedger(context, MainDestination.orders),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('查看更多', style: theme.textTheme.bodySmall),
                        const SizedBox(width: 2),
                        MiuixIcon(
                          vector: MiuixIcons.os4.chevronForward,
                          size: 14,
                          tint: theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            children: [
              if (items.isEmpty)
                const _EmptyOrders()
              else
                for (var index = 0; index < items.length; index++) ...[
                  if (index > 0)
                    HyperDivider(
                      height: 1,
                      thickness: 0.5,
                      indent: 64,
                      endIndent: 16,
                      color: divider,
                    ),
                  _RecentOrderRow(item: items[index]),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyOrders extends StatelessWidget {
  const _EmptyOrders();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 150),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HyperIcon(
                Icons.receipt_long_outlined,
                size: 34,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 10),
              Text('暂无订单', style: theme.textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentOrderRow extends StatelessWidget {
  const _RecentOrderRow({required this.item});

  final RecentOrderItem item;

  @override
  Widget build(BuildContext context) {
    final date = item.orderDate ?? item.collectedAt;
    final caption = switch (date) {
      null => '日期不详',
      _ when item.orderDate == null => '录入 ${date.month}月',
      _ when item.collectedAt != null && date.year != item.collectedAt!.year =>
        '${date.year}年${date.month}月',
      _ => '${date.month}月',
    };
    final timestamps = [
      if (item.orderDate != null)
        '订单 ${DateFormatter.formatDisplay(item.orderDate)}',
      if (item.collectedAt != null)
        '录入 ${DateFormatter.formatDisplayWithTime(item.collectedAt)}',
    ];
    return HyperTooltip(
      message: timestamps.join('\n'),
      child: LedgerEntryRow(
        mark: LedgerMark.forMeal(item.mealTime),
        showMonth: true,
        key: ValueKey('recent-order-${item.id ?? 'unknown'}'),
        day: date?.day.toString().padLeft(2, '0') ?? '',
        dateCaption: caption,
        title: item.title,
        subtitle: _metadata(item),
        amount: DateFormatter.formatAmount(item.amount),
        relationLabel: item.hasInvoice ? '已关联发票' : '未关联发票',
        relationTone: item.hasInvoice
            ? LedgerRelationTone.linked
            : LedgerRelationTone.neutral,
        onTap: item.id == null
            ? null
            : () => context.push('/orders/${item.id}'),
      ),
    );
  }

  static String _metadata(RecentOrderItem item) {
    final parts = <String>[];
    final mealTime = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(item.mealTime),
    );
    if (mealTime != '-') parts.add(mealTime);
    if (item.referenceNumber.isNotEmpty) {
      final tailLength = item.referenceNumber.length.clamp(0, 5);
      parts.add(
        '#${item.referenceNumber.substring(item.referenceNumber.length - tailLength)}',
      );
    }
    return parts.isEmpty ? '订单' : parts.join(' · ');
  }
}

class _HomeStatus extends StatelessWidget {
  const _HomeStatus({required this.top, this.onRetry});

  final double top;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(
              top: top,
              bottom: GlassNavigationBar.scrollClearance(context),
            ),
            child: onRetry == null
                ? const Center(child: HyperProgress())
                : EmptyState(
                    icon: Icons.error_outline,
                    title: '账本加载失败',
                    actionLabel: '重试',
                    actionIcon: Icons.refresh,
                    onAction: onRetry,
                  ),
          ),
        ),
      ],
    );
  }
}
