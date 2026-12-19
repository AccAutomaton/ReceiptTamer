import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/services/share_handler_service.dart';
import '../../providers/home_overview_provider.dart';
import '../../widgets/common/app_button.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/scroll_edge_fog.dart';

/// The app's filing desk: a task directory followed by recent orders.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static const _regularBottomClearance = 120.0;
  static const _compactBottomClearance = 112.0;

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
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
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
        titleSpacing: 22,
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
        bottomHeight: textScale >= 1.7 ? 44 : 28,
        bottomInset: GlassNavigationBar.contentFadeInset(context),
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
    final bottomClearance = compact
        ? HomeScreen._compactBottomClearance
        : HomeScreen._regularBottomClearance;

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
              bottomClearance + MediaQuery.paddingOf(context).bottom,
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

enum _DirectoryLayout { regular, compact, stacked }

class _FilingDirectory extends StatelessWidget {
  const _FilingDirectory({required this.overview});

  final HomeOverview overview;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      key: const ValueKey('home-directory-card'),
      builder: (context, constraints) {
        // Let labels wrap and tools stack at larger accessibility sizes.
        final width =
            constraints.maxWidth / AppTypography.accessibilityScaleOf(context);
        final layout = switch (width) {
          < 250 => _DirectoryLayout.stacked,
          < 330 => _DirectoryLayout.compact,
          _ => _DirectoryLayout.regular,
        };
        return _content(context, layout);
      },
    );
  }

  Widget _content(BuildContext context, _DirectoryLayout layout) {
    final stacked = layout == _DirectoryLayout.stacked;
    final mealProof = _DirectoryTool(
      key: const ValueKey('home-meal-proof-action'),
      icon: Icons.restaurant_rounded,
      tint: const Color(0xFF13AE86),
      title: '用餐证明导出',
      description: '选择订单生成 PDF',
      compact: layout == _DirectoryLayout.compact,
      onTap: () => context.push('/export/meal-proof'),
    );
    final invoice = _DirectoryTool(
      key: const ValueKey('home-invoice-export-action'),
      icon: Icons.article_rounded,
      tint: const Color(0xFFFF8B33),
      title: '发票导出',
      description: '选择发票生成 PDF',
      compact: layout == _DirectoryLayout.compact,
      onTap: () => context.push('/export/invoice'),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IntrinsicHeight(
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 21),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: _DirectoryStat(
                    key: const ValueKey('home-order-stat-column'),
                    value: overview.orderCount,
                    label: '订单总数',
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: _DirectoryStat(
                    key: const ValueKey('home-invoice-stat-column'),
                    value: overview.invoiceCount,
                    label: '发票总数',
                  ),
                ),
                Expanded(
                  flex: stacked ? 5 : 4,
                  child: _DirectoryStat(
                    key: const ValueKey('home-uninvoiced-stat-column'),
                    value: overview.uninvoicedOrderCount,
                    label: '未关联订单',
                    emphasized: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        _DirectoryTask(
          key: const ValueKey('home-invoice-assistant-action'),
          layout: layout,
          shopCount: overview.uninvoicedShopCount,
          orderCount: overview.uninvoicedOrderCount,
          onTap: () => context.push('/invoice-assistant'),
        ),
        const SizedBox(height: 10),
        if (stacked)
          Column(children: [mealProof, const SizedBox(height: 10), invoice])
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: mealProof),
                const SizedBox(width: 10),
                Expanded(child: invoice),
              ],
            ),
          ),
      ],
    );
  }
}

class _DirectoryStat extends StatelessWidget {
  const _DirectoryStat({
    super.key,
    required this.value,
    required this.label,
    this.emphasized = false,
  });

  final int value;
  final String label;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = emphasized
        ? theme.colorScheme.primary
        : AppPalette.textPrimaryFor(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: color,
              fontSize: 28,
              fontWeight: FontWeight.w500,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DirectoryTask extends StatelessWidget {
  const _DirectoryTask({
    super.key,
    required this.layout,
    required this.shopCount,
    required this.orderCount,
    required this.onTap,
  });

  final _DirectoryLayout layout;
  final int shopCount;
  final int orderCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final fill = AppEntityTokens.fillFor(context);
    const seal = SizedBox.square(
      key: ValueKey('home-assistant-icon-seal'),
      dimension: 48,
      child: CustomPaint(painter: _PendingReceipts()),
    );
    final copy = Column(
      key: const ValueKey('home-assistant-copy-column'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('待关联订单', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Wrap(
          spacing: 10,
          runSpacing: 2,
          children: [
            _AssistantMetric(value: shopCount, label: '家店铺'),
            _AssistantMetric(value: orderCount, label: '笔订单'),
          ],
        ),
      ],
    );
    final action = Container(
      key: const ValueKey('home-assistant-action-mark'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: ShapeDecoration(
        color: theme.colorScheme.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Text(
        '查看未关联订单',
        textAlign: TextAlign.center,
        style: theme.textTheme.labelMedium?.copyWith(color: accent),
      ),
    );
    return Semantics(
      button: true,
      label: '待关联订单，$shopCount 家店铺，$orderCount 笔订单',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    seal,
                    const SizedBox(width: 14),
                    Expanded(child: copy),
                    if (layout == _DirectoryLayout.regular) ...[
                      const SizedBox(width: 6),
                      action,
                    ],
                  ],
                ),
                if (layout != _DirectoryLayout.regular) ...[
                  const SizedBox(height: 12),
                  action,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A pair of loose receipts, drawn at the scale of a system app icon.
class _PendingReceipts extends CustomPainter {
  const _PendingReceipts();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48, size.height / 48);
    final paper = Path()
      ..moveTo(8, 9)
      ..quadraticBezierTo(8, 4, 13, 4)
      ..lineTo(35, 4)
      ..quadraticBezierTo(40, 4, 40, 9)
      ..lineTo(40, 41)
      ..quadraticBezierTo(40, 44, 37, 42.5)
      ..lineTo(32, 39)
      ..lineTo(24, 43)
      ..lineTo(16, 39)
      ..lineTo(11, 42.5)
      ..quadraticBezierTo(8, 44, 8, 41)
      ..close();
    void tilt(double angle) {
      canvas.translate(24, 24);
      canvas.rotate(angle);
      canvas.translate(-24, -24);
    }

    canvas.save();
    tilt(0.22);
    canvas.translate(3, -1);
    canvas.drawPath(paper, Paint()..color = const Color(0xFF9CCBFF));
    canvas.restore();
    tilt(-0.14);
    canvas.translate(-2, 2);
    final ink = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF65B7FF), Color(0xFF1264FF), Color(0xFF4060F5)],
      ).createShader(const Rect.fromLTWH(7, 5, 32, 40));
    canvas.drawPath(paper, ink);
    final stroke = Paint()
      ..color = Colors.white
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    canvas.drawLine(const Offset(15, 14), const Offset(24, 14), stroke);
    canvas.drawLine(
      const Offset(15, 21),
      const Offset(33, 21),
      stroke..color = const Color(0xEEFFFFFF),
    );
    canvas.drawLine(
      const Offset(15, 28),
      const Offset(29, 28),
      stroke..color = const Color(0xB4FFFFFF),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PendingReceipts oldDelegate) => false;
}

class _AssistantMetric extends StatelessWidget {
  const _AssistantMetric({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Text.rich(
      TextSpan(
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
        children: [
          TextSpan(
            text: '$value',
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w400,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
          TextSpan(text: ' $label'),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

class _DirectoryTool extends StatelessWidget {
  const _DirectoryTool({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    required this.description,
    required this.compact,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String description;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final leading = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(tint, Colors.white, 0.18)!, tint],
        ),
      ),
      child: SizedBox.square(
        dimension: 34,
        child: Icon(icon, size: 21, color: Colors.white),
      ),
    );
    final copy = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            color: AppPalette.textPrimaryFor(context),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          description,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    return Semantics(
      button: true,
      label: '$title，$description',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: AppEntityTokens.fillFor(context),
        borderRadius: BorderRadius.circular(21),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [leading, const SizedBox(height: 8), copy],
                  )
                : Row(
                    children: [
                      leading,
                      const SizedBox(width: 10),
                      Expanded(child: copy),
                    ],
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
    final theme = Theme.of(context);
    final textScale = AppTypography.accessibilityScaleOf(context);
    final stacked = textScale >= 1.7;
    final route = '/orders/${item.id}';

    final mainCopy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          maxLines: stacked ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: AppPalette.textPrimaryFor(context),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          _metadata(item),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final endCopy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          DateFormatter.formatAmount(item.amount),
          maxLines: 1,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.onSurface,
            fontSize: 16,
            fontWeight: FontWeight.w500,
            fontFamily: AppTypography.numberFamily,
            fontFeatures: AppTypography.tabularFigures,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          _relationLabel(item),
          maxLines: 1,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    return Semantics(
      button: item.id != null,
      label: '订单，${item.title}，${_relationLabel(item)}',
      child: InkWell(
        key: ValueKey('recent-order-${item.id ?? 'unknown'}'),
        onTap: item.id == null ? null : () => context.push(route),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: stacked ? 106 : 72),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ArchiveDate(date: item.collectedAt),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(5, 12, 16, 12),
                    child: stacked
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              mainCopy,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: endCopy,
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: mainCopy),
                              const SizedBox(width: 8),
                              endCopy,
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _metadata(RecentOrderItem item) {
    final parts = <String>['订单'];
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
    return parts.join(' · ');
  }

  static String _relationLabel(RecentOrderItem item) {
    if (!item.hasInvoice) {
      return '未关联发票';
    }
    return '已关联发票';
  }
}

class _ArchiveDate extends StatelessWidget {
  const _ArchiveDate({required this.date});

  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SizedBox(
      width: 58,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            date?.day.toString().padLeft(2, '0') ?? '--',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w500,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            date == null ? '未知' : '${date!.month}月',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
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
