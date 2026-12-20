import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';

/// Empty state component with icon and message
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final HyperTone actionTone;
  final String? actionHint;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final Widget? customWidget;
  final double iconSize;
  final bool isCompact;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.actionTone = HyperTone.primary,
    this.actionHint,
    this.actionIcon,
    this.onAction,
    this.customWidget,
    this.iconSize = 64,
    this.isCompact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final size = MediaQuery.sizeOf(context);
    if ((!isCompact || onAction == null) &&
        size.height < 480 &&
        size.width > size.height &&
        customWidget == null &&
        subtitle == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              HyperIcon(
                icon,
                size: 32,
                color: colorScheme.onSurfaceVariant.withValues(alpha: .48),
              ),
              Text(
                title,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (actionLabel != null && onAction != null) _action(),
            ],
          ),
        ),
      );
    }

    if (isCompact) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: onAction == null ? 12 : 6,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (actionLabel == null || onAction == null) ...[
                HyperIcon(
                  icon,
                  size: iconSize * 0.7,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 12),
              ],
              _fitShortLabel(
                title,
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 6),
                _action(),
              ],
            ],
          ),
        ),
      );
    }

    if (customWidget != null) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Center(child: customWidget),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            HyperIcon(
              icon,
              size: iconSize,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 24),
              _action(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fitShortLabel(String text, Widget label) =>
      text.characters.length <= 10
      ? FittedBox(fit: BoxFit.scaleDown, child: label)
      : label;

  Widget _action() {
    final label = actionLabel!;
    final button = HyperAction(
      tone: actionTone,
      onPressed: onAction,
      icon: actionIcon == null ? null : HyperIcon(actionIcon!),
      semanticLabel: label,
      child: _fitShortLabel(label, Text(label)),
    );
    return actionHint == null
        ? button
        : HyperTooltip(message: actionHint!, child: button);
  }
}

/// Empty state for orders
class EmptyOrders extends StatelessWidget {
  final VoidCallback? onAdd;

  const EmptyOrders({super.key, this.onAdd});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.receipt_long_outlined,
      title: '暂无订单',
      actionIcon: Icons.add,
      actionLabel: '添加订单',
      onAction: onAdd,
    );
  }
}

/// Empty state for invoices
class EmptyInvoices extends StatelessWidget {
  final VoidCallback? onAdd;

  const EmptyInvoices({super.key, this.onAdd});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.description_outlined,
      title: '暂无发票',
      actionIcon: Icons.add,
      actionLabel: '添加发票',
      onAction: onAdd,
    );
  }
}

/// Empty state for search results
class EmptySearchResults extends StatelessWidget {
  final VoidCallback? onClear;

  const EmptySearchResults({super.key, this.onClear});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.search_off,
      title: '无匹配结果',
      actionLabel: '清除搜索',
      actionIcon: Icons.clear_rounded,
      onAction: onClear,
    );
  }
}

/// Empty state for errors
class EmptyError extends StatelessWidget {
  final String? message;
  final VoidCallback? onRetry;

  const EmptyError({super.key, this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline,
      title: '加载失败',
      subtitle: message,
      actionIcon: Icons.refresh_rounded,
      actionLabel: onRetry != null ? '重试' : null,
      onAction: onRetry,
    );
  }
}

/// Empty state for network issues
class EmptyNetwork extends StatelessWidget {
  final VoidCallback? onRetry;

  const EmptyNetwork({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.cloud_off,
      title: onRetry == null ? '网络连接失败，请检查网络设置' : '网络连接失败',
      actionIcon: Icons.refresh_rounded,
      actionHint: '检查网络设置后重试',
      actionLabel: '重试',
      onAction: onRetry,
    );
  }
}

/// Compact empty state for small spaces
class EmptyStateCompact extends StatelessWidget {
  final String message;

  const EmptyStateCompact({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.inbox_outlined,
      title: message,
      iconSize: 48,
      isCompact: true,
    );
  }
}
