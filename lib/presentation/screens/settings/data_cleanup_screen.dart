import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

import '../../providers/cleanup_provider.dart';

/// Data cleanup mode selection screen
class DataCleanupScreen extends ConsumerStatefulWidget {
  const DataCleanupScreen({super.key});

  @override
  ConsumerState<DataCleanupScreen> createState() => _DataCleanupScreenState();
}

class _DataCleanupScreenState extends ConsumerState<DataCleanupScreen> {
  CleanupMode _selectedMode = CleanupMode.orders;

  @override
  void initState() {
    super.initState();
    // Initialize provider with default mode
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(cleanupProvider.notifier).setMode(_selectedMode);
    });
  }

  void _navigateToCleanupScreen() {
    // Update provider with selected mode
    ref.read(cleanupProvider.notifier).setMode(_selectedMode);

    // Navigate to appropriate cleanup screen
    if (_selectedMode == CleanupMode.orders) {
      context.push('/settings/cleanup/orders');
    } else {
      context.push('/settings/cleanup/invoices');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: HyperBar(title: const Text('清理数据')),
      body: ScrollEdgeFog(
        showBottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            24,
            16,
            24 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          children: [
            AppCard(
              semanticContainer: false,
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _modeOption(
                    mode: CleanupMode.orders,
                    icon: Icons.receipt_long_rounded,
                    color: FeatureIcon.blue,
                    title: '根据订单清理',
                  ),
                  const Divider(indent: 64, endIndent: 16, height: 1),
                  _modeOption(
                    mode: CleanupMode.invoices,
                    icon: Icons.article_rounded,
                    color: FeatureIcon.orange,
                    title: '根据发票清理',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HyperIcon(
                    Icons.warning_amber_rounded,
                    color: colors.error,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _selectedMode == CleanupMode.orders
                            ? '删除订单时可选择同时删除关联发票。删除后无法恢复。'
                            : '删除发票时可选择同时删除关联订单。删除后无法恢复。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            HyperAction(
              onPressed: _navigateToCleanupScreen,
              icon: const HyperIcon(Icons.arrow_forward_rounded),
              child: const Text('下一步'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeOption({
    required CleanupMode mode,
    required IconData icon,
    required String title,
    required Color color,
  }) {
    final selected = _selectedMode == mode;
    final theme = Theme.of(context);
    void choose() {
      setState(() => _selectedMode = mode);
      ref.read(cleanupProvider.notifier).setMode(mode);
    }

    return Semantics(
      label: title,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      onTap: choose,
      excludeSemantics: true,
      child: HyperPreference(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: FeatureIcon(icon, color: color),
        title: Text(title, style: theme.textTheme.bodyLarge),
        trailing: HyperIcon(
          selected ? Icons.check_circle_rounded : Icons.circle_outlined,
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outline,
        ),
        onTap: choose,
      ),
    );
  }
}
