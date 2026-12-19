import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/preference_page.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';

class DataCleanupScreen extends StatelessWidget {
  const DataCleanupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PreferencePage(
      title: '数据清理',
      tint: const Color(0xFFFFB777),
      onRefresh: null,
      children: [
        AppCard(
          semanticContainer: false,
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              _modeOption(
                onTap: () => context.push('/settings/cleanup/orders'),
                icon: Icons.receipt_long_rounded,
                color: FeatureIcon.blue,
                title: '根据订单清理',
              ),
              const HyperDivider(indent: 64, endIndent: 16, height: 1),
              _modeOption(
                onTap: () => context.push('/settings/cleanup/invoices'),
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
                child: Text(
                  '可同时删除关联单据。删除后无法恢复。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modeOption({
    required VoidCallback onTap,
    required IconData icon,
    required String title,
    required Color color,
  }) => HyperPreference(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    leading: FeatureIcon(icon, color: color),
    title: Text(title),
    trailing: const HyperIcon(Icons.chevron_right_rounded),
    onTap: onTap,
  );
}
