import 'dart:math' as math;

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/services/share_handler_service.dart';
import '../../hyper/hyper_canvas.dart';
import '../../hyper/hyper_flow.dart';
import '../../hyper/hyper_press.dart';
import '../../providers/home_overview_provider.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/ledger_month_sheet.dart';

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
              Container(
                width: 42,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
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
    ref.invalidate(homeOverviewProvider);
    await ref.read(homeOverviewProvider.future);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(homeOverviewProvider);
    return HyperFlow(
      title: '首页',
      background: const HyperCanvas(),
      actions: [
        HyperTool(
          key: const ValueKey('home-add-action'),
          symbol: MiuixIcons.os4.add,
          tooltip: '新增订单或发票',
          onPressed: () => _openAddSheet(context),
          persistent: true,
        ),
        const SizedBox(width: 8),
        HyperTool(
          key: const ValueKey('home-settings-action'),
          symbol: MiuixIcons.os4.settings,
          tooltip: '设置',
          onPressed: () => context.push('/settings'),
          persistent: true,
        ),
        const SizedBox(width: 6),
      ],
      onRefresh: () => _refresh(ref),
      content: (context, top) => overview.when(
        skipLoadingOnRefresh: true,
        data: (data) => _HomeScroll(overview: data, top: top),
        loading: () => const _HomeLoading(),
        error: (error, stackTrace) =>
            _HomeError(onRetry: () => ref.invalidate(homeOverviewProvider)),
      ),
    );
  }
}

class _HomeScroll extends StatelessWidget {
  const _HomeScroll({required this.overview, required this.top});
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
          padding: EdgeInsets.only(top: top + 6),
          sliver: SliverList.list(
            children: [
              _Overview(overview: overview),
              const SizedBox(height: 8),
              Container(
                padding: EdgeInsets.fromLTRB(
                  0,
                  10,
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
  const _Overview({required this.overview});
  final HomeOverview overview;

  @override
  Widget build(BuildContext context) {
    final orders = _Total(
      key: const ValueKey('home-order-stat-column'),
      label: '订单总数',
      value: overview.orderCount,
      onTap: () => context.go('/orders'),
    );
    final invoices = _Total(
      key: const ValueKey('home-invoice-stat-column'),
      label: '发票总数',
      value: overview.invoiceCount,
      onTap: () => context.go('/invoices'),
    );
    final proof = _ExportTool(
      key: const ValueKey('home-meal-proof-action'),
      color: FeatureIcon.jade,
      label: '用餐证明导出',
      hint: '选择订单生成 PDF',
      onTap: () => context.push('/export/meal-proof'),
    );
    final invoice = _ExportTool(
      key: const ValueKey('home-invoice-export-action'),
      color: FeatureIcon.orange,
      label: '发票导出',
      hint: '选择发票生成 PDF',
      onTap: () => context.push('/export/invoice'),
    );

    final scale = AppTypography.accessibilityScaleOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: LayoutBuilder(
          key: const ValueKey('home-directory-card'),
          builder: (context, box) {
            final reflow = box.maxWidth / scale < 332;
            final dial = _PendingDial(
              key: const ValueKey('home-invoice-assistant-action'),
              count: overview.uninvoicedOrderCount,
              shops: overview.uninvoicedShopCount,
              total: overview.orderCount,
              diameter: reflow
                  ? math.min(box.maxWidth, (168 * scale).clamp(164.0, 254.0))
                  : (box.maxWidth * .47).clamp(156.0, 218.0),
              onTap: () => context.push('/invoice-assistant'),
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (reflow) ...[
                  Center(child: dial),
                  Row(
                    children: [
                      Expanded(child: orders),
                      Expanded(child: invoices),
                    ],
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(child: orders),
                      dial,
                      Expanded(child: invoices),
                    ],
                  ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: DecoratedBox(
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
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: box.maxWidth / scale < 258
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [proof, invoice],
                            )
                          : Row(
                              children: [
                                Expanded(child: proof),
                                Container(
                                  width: 1,
                                  height: 28,
                                  color: Theme.of(
                                    context,
                                  ).dividerColor.withValues(alpha: .22),
                                ),
                                Expanded(child: invoice),
                              ],
                            ),
                    ),
                  ),
                ),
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
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '$label，$value',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: HyperPress(
        onTap: onTap,
        scale: .94,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 10),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$value',
                  style: AppTypography.amount(context, fontSize: 28),
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(width: 2),
                    MiuixIcon(
                      vector: MiuixIcons.os4.chevronForward,
                      size: 12,
                      tint: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingDial extends StatelessWidget {
  const _PendingDial({
    super.key,
    required this.count,
    required this.total,
    required this.shops,
    required this.diameter,
    required this.onTap,
  });
  final int count;
  final int total;
  final int shops;
  final double diameter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fraction = total == 0 ? 0.0 : (count / total).clamp(0.0, 1.0);
    final hint =
        '已关联 ${math.max(0, total - count)} 笔 · 待关联 ${(fraction * 100).round()}%';
    return Semantics(
      label: '待关联订单，$shops 家店铺，$count 笔订单',
      button: true,
      onTap: onTap,
      hint: hint,
      excludeSemantics: true,
      child: Tooltip(
        message: hint,
        child: HyperPress(
          onTap: onTap,
          borderRadius: BorderRadius.circular(diameter / 2),
          scale: .96,
          child: SizedBox.square(
            dimension: diameter,
            child: TweenAnimationBuilder<double>(
              key: const ValueKey('home-pending-fraction'),
              duration: AppMotion.adaptive(
                context,
                const Duration(milliseconds: 650),
              ),
              curve: Curves.easeOutCubic,
              tween: Tween(begin: 0, end: fraction),
              builder: (context, value, child) => CustomPaint(
                painter: _FilingGauge(
                  value,
                  dark: AppPalette.isDark(context),
                  contrast: MediaQuery.highContrastOf(context),
                ),
                child: child,
              ),
              child: Center(
                child: SizedBox(
                  width: diameter * .68,
                  height: diameter * .67,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '待关联订单',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w500),
                            ),
                            const SizedBox(width: 2),
                            MiuixIcon(
                              vector: MiuixIcons.os4.chevronForward,
                              key: const ValueKey('home-assistant-action-mark'),
                              size: 14,
                              tint: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        Text(
                          '$count',
                          style: AppTypography.amount(
                            context,
                            fontSize: 56,
                          ).copyWith(height: 1.19, letterSpacing: -1.3),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$shops 家店铺',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The coloured span is the exact ratio of orders without an invoice.
/// Neither the number of invoices nor the total paid is its denominator.
class _FilingGauge extends CustomPainter {
  const _FilingGauge(
    this.fraction, {
    required this.dark,
    required this.contrast,
  });
  final double fraction;
  final bool dark;
  final bool contrast;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide;
    final r = d * .425;
    final stroke = d * .065;
    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: r);
    const start = math.pi * .738;
    const length = math.pi * 1.524;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke
      ..color = contrast
          ? (dark ? const Color(0xFF50535A) : const Color(0xFFB6C3D3))
          : (dark ? const Color(0xFF36475A) : const Color(0xFFD6E8FA));
    canvas.drawArc(rect, start, length, false, pen);
    if (fraction > 0) {
      final progress = fraction * length;
      final shader = SweepGradient(
        startAngle: 0,
        endAngle: progress + .12,
        transform: const GradientRotation(start - .06),
        colors: dark
            ? const [Color(0xFF2774FF), Color(0xFF39AEFF), Color(0xFF6DF3EE)]
            : const [Color(0xFF2254FF), Color(0xFF0F97FF), Color(0xFF17D4DB)],
      ).createShader(rect);
      if (!contrast) {
        canvas.drawArc(
          rect.shift(const Offset(0, 3)),
          start,
          progress,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = stroke * .95
            ..color = const Color(0x40379FFA)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawArc(rect, start, progress, false, pen..shader = shader);
      final angle = start + progress;
      final end = center + Offset(math.cos(angle), math.sin(angle)) * r;
      canvas.drawCircle(end, stroke * .27, Paint()..color = Colors.white);
    }
    final tick = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 50; i++) {
      final a = start + length * i / 50;
      final v = Offset(math.cos(a), math.sin(a));
      final major = i % 5 == 0;
      tick
        ..color = (dark ? Colors.white : const Color(0xFF275386)).withValues(
          alpha: major ? .46 : .22,
        )
        ..strokeWidth = major ? 1.4 : .85;
      canvas.drawLine(
        center + v * (.478 * d),
        center + v * ((major ? .5 : .489) * d),
        tick,
      );
    }
  }

  @override
  bool shouldRepaint(_FilingGauge oldDelegate) =>
      fraction != oldDelegate.fraction ||
      dark != oldDelegate.dark ||
      contrast != oldDelegate.contrast;
}

class _ExportTool extends StatelessWidget {
  const _ExportTool({
    super.key,
    required this.label,
    required this.hint,
    required this.color,
    required this.onTap,
  });
  final String label;
  final String hint;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = _PdfIcon(color: color);
    final text = Text(label, style: Theme.of(context).textTheme.labelLarge);
    return Semantics(
      button: true,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: hint,
        child: HyperPress(
          borderRadius: BorderRadius.circular(21),
          onTap: onTap,
          scale: .96,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: LayoutBuilder(
              builder: (context, box) {
                final em = MediaQuery.textScalerOf(context).scale(14);
                if (box.maxWidth < em * 6 + 39) {
                  return Column(
                    children: [icon, const SizedBox(height: 5), text],
                  );
                }
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    icon,
                    const SizedBox(width: 9),
                    Flexible(child: text),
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

class _PdfIcon extends StatelessWidget {
  const _PdfIcon({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DocumentPainter(color),
    child: const SizedBox(
      width: 30,
      height: 35,
      child: Align(
        alignment: Alignment(0, 0.48),
        child: Text(
          'PDF',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

class _DocumentPainter extends CustomPainter {
  const _DocumentPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(6, 0)
      ..lineTo(20, 0)
      ..lineTo(30, 10)
      ..lineTo(30, 29)
      ..quadraticBezierTo(30, 35, 24, 35)
      ..lineTo(6, 35)
      ..quadraticBezierTo(0, 35, 0, 29)
      ..lineTo(0, 6)
      ..quadraticBezierTo(0, 0, 6, 0)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(color, Colors.white, 0.26)!,
            color,
            Color.lerp(color, Colors.black, 0.12)!,
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      Path()
        ..moveTo(20, 0)
        ..lineTo(20, 6)
        ..quadraticBezierTo(20, 10, 24, 10)
        ..lineTo(30, 10)
        ..close(),
      Paint()..color = const Color(0x98FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_DocumentPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _RecentOrders extends StatelessWidget {
  const _RecentOrders({required this.items});

  final List<RecentOrderItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final divider = AppEntityTokens.borderFor(context);
    return Column(
      key: const ValueKey('home-recent-orders-sheet'),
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
                onTap: () => context.go('/orders'),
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
                    Divider(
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
    final date = item.collectedAt;
    return LedgerEntryRow(
      mark: LedgerMark.forMeal(item.mealTime),
      showMonth: true,
      key: ValueKey('recent-order-${item.id ?? 'unknown'}'),
      day: date?.day.toString().padLeft(2, '0') ?? '--',
      dateCaption: date == null ? '未知' : '${date.month}月',
      title: item.title,
      subtitle: _metadata(item),
      amount: DateFormatter.formatAmount(item.amount),
      relationLabel: item.hasInvoice ? '已关联发票' : '未关联发票',
      relationTone: item.hasInvoice
          ? LedgerRelationTone.linked
          : LedgerRelationTone.neutral,
      onTap: item.id == null ? null : () => context.push('/orders/${item.id}'),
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

class _HomeLoading extends StatelessWidget {
  const _HomeLoading();

  @override
  Widget build(BuildContext context) {
    return const CustomScrollView(
      physics: AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: HyperProgress()),
        ),
      ],
    );
  }
}

class _HomeError extends StatelessWidget {
  const _HomeError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HyperIcon(
                    Icons.cloud_off_outlined,
                    size: 38,
                    color: theme.colorScheme.onSurface,
                  ),
                  const SizedBox(height: 12),
                  Text('加载失败', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 16),
                  HyperAction(
                    onPressed: onRetry,
                    icon: const HyperIcon(Icons.refresh),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
