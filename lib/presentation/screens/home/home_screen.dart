import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/services/share_handler_service.dart';
import '../../providers/home_overview_provider.dart';
import '../../widgets/common/app_button.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/ledger_month_sheet.dart';
import '../../widgets/common/scroll_edge_fog.dart';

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
                      subtitle: '图片 $images · PDF $pdfs',
                      onTap: () => Navigator.pop(context, '/share'),
                    ),
                  );
                },
              ),
              GlassActionTile(
                icon: Icons.receipt_long,
                title: '添加订单',
                subtitle: '导入订单截图',
                onTap: () => Navigator.pop(context, '/orders/new'),
              ),
              const SizedBox(height: 6),
              GlassActionTile(
                icon: Icons.description,
                color: FeatureIcon.orange,
                title: '添加发票',
                subtitle: '导入图片或 PDF',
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
    final textScale = AppTypography.accessibilityScaleOf(context);
    final toolbarHeight = (72 + (textScale - 1).clamp(0, 1) * 24).toDouble();

    return Scaffold(
      extendBody: true,
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        toolbarHeight: toolbarHeight,
        centerTitle: false,
        titleSpacing: 18,
        title: const _HomeTitle(),
        actions: [
          AppIconButton(
            key: const ValueKey('home-add-action'),
            icon: Icons.add_rounded,
            tooltip: '新增订单或发票',
            onPressed: () => _openAddSheet(context),
          ),
          AppIconButton(
            key: const ValueKey('home-settings-action'),
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onPressed: () => context.push('/settings'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: ScrollEdgeFog(
        topHeight: textScale >= 1.7 ? 24 : 14,
        showBottom: false,
        child: overview.when(
          skipLoadingOnRefresh: true,
          data: (data) =>
              _HomeScroll(overview: data, onRefresh: () => _refresh(ref)),
          loading: () => const _HomeLoading(),
          error: (error, stackTrace) =>
              _HomeError(onRetry: () => ref.invalidate(homeOverviewProvider)),
        ),
      ),
    );
  }
}

class _HomeTitle extends StatelessWidget {
  const _HomeTitle();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppTypography.preserveOriginalSize(
          child: Text(
            '首页',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: AppPalette.textPrimaryFor(context),
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _HomeScroll extends StatelessWidget {
  const _HomeScroll({required this.overview, required this.onRefresh});

  final HomeOverview overview;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 380;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const ValueKey('home-scroll-view'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 16,
              8,
              compact ? 12 : 16,
              GlassNavigationBar.scrollClearance(context),
            ),
            sliver: SliverList.list(
              children: [
                _FilingDirectory(overview: overview),
                const SizedBox(height: 14),
                _RecentOrders(items: overview.recentOrders),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilingDirectory extends StatelessWidget {
  const _FilingDirectory({required this.overview});
  final HomeOverview overview;

  @override
  Widget build(BuildContext context) {
    final orders = _DirectoryStat(
      key: const ValueKey('home-order-stat-column'),
      value: overview.orderCount,
      label: '订单总数',
      onTap: () => context.go('/orders'),
    );
    final invoices = _DirectoryStat(
      key: const ValueKey('home-invoice-stat-column'),
      value: overview.invoiceCount,
      label: '发票总数',
      onTap: () => context.go('/invoices'),
    );
    final mealProof = _DirectoryTool(
      key: const ValueKey('home-meal-proof-action'),
      color: FeatureIcon.jade,
      title: '用餐证明导出',
      hint: '选择订单生成 PDF',
      onTap: () => context.push('/export/meal-proof'),
    );
    final invoice = _DirectoryTool(
      key: const ValueKey('home-invoice-export-action'),
      color: FeatureIcon.orange,
      title: '发票导出',
      hint: '选择发票生成 PDF',
      onTap: () => context.push('/export/invoice'),
    );
    return LayoutBuilder(
      key: const ValueKey('home-directory-card'),
      builder: (context, constraints) {
        final scaledWidth =
            constraints.maxWidth / AppTypography.accessibilityScaleOf(context);
        final rule = Divider(
          color: AppEntityTokens.borderFor(context),
          height: 1,
          thickness: 0.5,
          indent: 18,
          endIndent: 18,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PaperSurface(
              child: Column(
                children: [
                  _PendingOrders(
                    key: const ValueKey('home-invoice-assistant-action'),
                    shopCount: overview.uninvoicedShopCount,
                    orderCount: overview.uninvoicedOrderCount,
                    compact: scaledWidth < 275,
                    onTap: () => context.push('/invoice-assistant'),
                  ),
                  rule,
                  if (scaledWidth < 260) ...[
                    orders,
                    rule,
                    invoices,
                  ] else
                    Row(
                      children: [
                        Expanded(child: orders),
                        Expanded(child: invoices),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (scaledWidth < 252)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [mealProof, const SizedBox(height: 8), invoice],
              )
            else
              Row(
                children: [
                  Expanded(child: mealProof),
                  const SizedBox(width: 10),
                  Expanded(child: invoice),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _DirectoryStat extends StatelessWidget {
  const _DirectoryStat({
    super.key,
    required this.value,
    required this.label,
    required this.onTap,
  });
  final int value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label，$value',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(17, 10, 10, 10),
            child: Row(
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$value',
                        style: AppTypography.amount(context, fontSize: 19),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: theme.colorScheme.outline,
                ),
              ],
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
    required this.orderCount,
    required this.shopCount,
    required this.compact,
    required this.onTap,
  });
  final int orderCount;
  final int shopCount;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = AppPalette.isDark(context);
    final title = Row(
      children: [
        Flexible(child: Text('待关联订单', style: theme.textTheme.titleMedium)),
        const SizedBox(width: 3),
        Icon(
          Icons.chevron_right_rounded,
          key: const ValueKey('home-assistant-action-mark'),
          color: colors.onSurfaceVariant,
          size: 20,
        ),
      ],
    );
    final artwork = ExcludeSemantics(
      child: SizedBox(
        key: const ValueKey('home-assistant-icon-seal'),
        width: compact ? 58 : 100,
        height: compact ? 52 : 88,
        child: const CustomPaint(painter: _PendingReceipts()),
      ),
    );
    final metrics = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            '$orderCount',
            style: AppTypography.amount(
              context,
              fontSize: compact ? 30 : 38,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '笔',
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.primary),
          ),
          const SizedBox(width: 18),
          Text(
            '$shopCount 家店铺',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      label: '待关联订单，$shopCount 家店铺，$orderCount 笔订单',
      onTap: onTap,
      excludeSemantics: true,
      child: Ink(
        decoration: BoxDecoration(
          gradient: MediaQuery.highContrastOf(context)
              ? null
              : RadialGradient(
                  center: const Alignment(0.74, -0.48),
                  radius: 1.36,
                  colors: dark
                      ? const [Color(0xFF203E65), Color(0x001C1C1E)]
                      : const [Color(0xFFDFEFFF), Color(0x00FFFFFF)],
                ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 13, 16, 12),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: title),
                          artwork,
                        ],
                      ),
                      const SizedBox(height: 4),
                      metrics,
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [title, const SizedBox(height: 8), metrics],
                        ),
                      ),
                      artwork,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Two slips and a small clock share the blue accent of the pending count.
class _PendingReceipts extends CustomPainter {
  const _PendingReceipts();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 88);
    final paper = Path()
      ..moveTo(22, 17)
      ..quadraticBezierTo(22, 9, 30, 9)
      ..lineTo(63, 9)
      ..quadraticBezierTo(71, 9, 71, 17)
      ..lineTo(71, 73)
      ..quadraticBezierTo(71, 76, 68, 75)
      ..lineTo(61, 70)
      ..lineTo(54, 75)
      ..lineTo(46, 70)
      ..lineTo(38, 75)
      ..lineTo(31, 70)
      ..lineTo(25, 75)
      ..quadraticBezierTo(22, 76, 22, 73)
      ..close();
    void slip(double angle, double offset, List<Color> colors) {
      canvas.translate(46 + offset, 44);
      canvas.rotate(angle);
      canvas.translate(-46, -44);
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ).createShader(const Rect.fromLTWH(22, 9, 49, 66));
      canvas.drawPath(paper, paint);
    }

    canvas.save();
    slip(0.22, 9, const [Color(0xFFCEEEFF), Color(0xFF659CFF)]);
    canvas.restore();
    canvas.save();
    slip(-0.15, -6, const [
      Color(0xFF78D2FF),
      Color(0xFF1877FE),
      Color(0xFF415AF7),
    ]);
    final stroke = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.6
      ..color = Colors.white;
    canvas.drawLine(const Offset(32, 24), const Offset(46, 24), stroke);
    canvas.drawLine(
      const Offset(32, 35),
      const Offset(60, 35),
      stroke..color = const Color(0xDFFFFFFF),
    );
    canvas.drawLine(
      const Offset(32, 45),
      const Offset(53, 45),
      stroke..color = const Color(0x9AFFFFFF),
    );
    canvas.restore();
    const center = Offset(69, 61);
    final circle = Rect.fromCircle(center: center, radius: 18);
    canvas.drawCircle(
      center.translate(0, 2),
      19,
      Paint()..color = const Color(0x28083381),
    );
    canvas.drawCircle(
      center,
      18,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFAFDFF), Color(0xFFE5F2FF), Color(0xFFB9D7FF)],
        ).createShader(circle),
    );
    canvas.drawCircle(
      center,
      17.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xDDFFFFFF),
    );
    canvas.drawPath(
      Path()
        ..moveTo(69, 51.5)
        ..lineTo(69, 61)
        ..lineTo(76, 65),
      stroke
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 3.2
        ..color = const Color(0xFF276AEC),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PendingReceipts oldDelegate) => false;
}

class _DirectoryTool extends StatelessWidget {
  const _DirectoryTool({
    super.key,
    required this.title,
    required this.color,
    required this.hint,
    required this.onTap,
  });
  final String title;
  final Color color;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = _PdfIcon(color: color);
    final label = Text(title, style: theme.textTheme.labelLarge);
    return Semantics(
      button: true,
      label: title,
      hint: hint,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: hint,
        child: _PaperSurface(
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final em = MediaQuery.textScalerOf(context).scale(14);
                    // Both buttons change layout together, based on the longer label.
                    if (bounds.maxWidth < em * 6 + 41) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [icon, const SizedBox(height: 7), label],
                      );
                    }
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        icon,
                        const SizedBox(width: 9),
                        Flexible(child: label),
                      ],
                    );
                  },
                ),
              ),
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
          padding: const EdgeInsets.only(left: 6, bottom: 3),
          child: Row(
            children: [
              Expanded(child: Text('最近订单', style: theme.textTheme.titleMedium)),
              TextButton(
                key: const ValueKey('home-recent-orders-more'),
                onPressed: () => context.go('/orders'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('查看更多', style: theme.textTheme.bodySmall),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ),
        ),
        _PaperSurface(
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
              Icon(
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

class _PaperSurface extends StatelessWidget {
  const _PaperSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(AppRadii.large));

    return Material(
      color: AppEntityTokens.fillFor(context),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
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
          child: Center(child: CircularProgressIndicator()),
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
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 38,
                    color: theme.colorScheme.onSurface,
                  ),
                  const SizedBox(height: 12),
                  Text('加载失败', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('重试'),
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
