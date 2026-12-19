import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../hyper/hyper_choices.dart';
import '../../hyper/hyper_divider.dart';
import '../../hyper/hyper_tooltip.dart';
import '../../widgets/common/app_card.dart';

class ProviderBalance extends StatelessWidget {
  const ProviderBalance({super.key, required this.account});

  final DeepSeekAccount account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final refreshed = account.refreshedAt;
    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(18),
      backgroundColor: theme.colorScheme.primaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('账户余额', style: theme.textTheme.titleMedium),
              if (refreshed != null)
                _figure(
                  '更新于 ${DateFormat('yyyy-MM-dd HH:mm').format(refreshed.toLocal())}',
                  theme.textTheme.bodySmall,
                ),
            ],
          ),
          for (final (index, balance) in account.balances.indexed) ...[
            if (index > 0) ...[
              const SizedBox(height: 12),
              const HyperDivider(),
            ],
            const SizedBox(height: 8),
            _figure(
              '${balance.total} ${balance.currency}',
              theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _figure('充值 ${balance.toppedUp}', theme.textTheme.bodyMedium),
                _figure('赠送 ${balance.granted}', theme.textTheme.bodyMedium),
              ],
            ),
          ],
          if (account.balances.isEmpty) const Text('暂未获取余额'),
          if (!account.available) ...[
            const SizedBox(height: 8),
            Text(
              '余额不足，请充值后刷新余额。',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

class ProviderUsage extends StatelessWidget {
  const ProviderUsage({
    super.key,
    required this.usage,
    required this.month,
    required this.onMonthChanged,
  });

  final DeepSeekUsage usage;
  final bool month;
  final ValueChanged<bool> onMonthChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cost = usage.estimatedCny;
    final count = NumberFormat.decimalPattern();
    final unknown = usage.input - usage.cacheHit - usage.cacheMiss;
    final missingCache = unknown > 0 && unknown == usage.input;
    return AppCard(
      semanticContainer: false,
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('本机用量', style: theme.textTheme.titleMedium),
              HyperSegments<bool>(
                compact: true,
                options: const {false: '今日', true: '本月'},
                selected: month,
                onChanged: onMonthChanged,
              ),
            ],
          ),
          const SizedBox(height: 10),
          _figure(
            usage.requests == 0
                ? '尚无请求'
                : cost == null
                ? '费用待确认'
                : '预估 ¥${cost.toStringAsFixed(6)}',
            theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 5,
            children: [
              _figure(
                '对话 ${count.format(usage.chatRequests)} 次',
                theme.textTheme.bodyMedium,
              ),
              _figure(
                '识别 ${count.format(usage.recognitionRequests)} 次',
                theme.textTheme.bodyMedium,
              ),
              _figure(
                '摘要 ${count.format(usage.summaryRequests)} 次',
                theme.textTheme.bodyMedium,
              ),
            ],
          ),
          if (usage.unconfirmed > 0) ...[
            const SizedBox(height: 6),
            Text(
              '另有 ${count.format(usage.unconfirmed)} 次用量未确认',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 12),
          const HyperDivider(),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final stack =
                  constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(15) * 15;
              final labelStyle =
                  (stack
                          ? theme.textTheme.bodySmall
                          : theme.textTheme.bodyMedium)
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (name, total) in [
                    ('输入 tokens', usage.input),
                    ('输出 tokens', usage.output),
                    ('缓存命中', missingCache ? null : usage.cacheHit),
                    ('缓存未命中', missingCache ? null : usage.cacheMiss),
                    if (unknown > 0) ('缓存状态未知', unknown),
                  ])
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: stack ? 6 : 3),
                      child: MergeSemantics(
                        child: Wrap(
                          spacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: stack ? constraints.maxWidth : null,
                              child: Text(name, style: labelStyle),
                            ),
                            _figure(
                              total == null ? '未报告' : count.format(total),
                              theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Text(
            '仅统计当前连接在这台设备上的请求。费用以供应商账单为准。',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Keep quantities and their units together, including with large system type.
Widget _figure(String value, TextStyle? style) {
  final text = FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      value,
      style: style?.copyWith(fontFeatures: AppTypography.tabularFigures),
    ),
  );
  return value.length <= 22 ? text : HyperTooltip(message: value, child: text);
}
