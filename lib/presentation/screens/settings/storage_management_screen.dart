import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/services/file_service.dart';
import '../../../data/services/share_handler_service.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_preference.dart';
import '../../hyper/hyper_progress.dart';
import '../../hyper/preference_page.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import '../../widgets/common/storage_ring_chart.dart';

class StorageManagementScreen extends StatefulWidget {
  const StorageManagementScreen({super.key, this.files});
  final FileService? files;

  @override
  State<StorageManagementScreen> createState() =>
      _StorageManagementScreenState();
}

class _StorageManagementScreenState extends State<StorageManagementScreen> {
  late final _files = widget.files ?? FileService();
  final _shared = ShareHandlerService().sharedMediaNotifier;
  Map<String, int>? _usage;
  bool _failed = false;
  bool _clearing = false;
  int _scan = 0;

  @override
  void initState() {
    super.initState();
    _shared.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _shared.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final scan = ++_scan;
    if (_failed) setState(() => _failed = false);
    try {
      final usage = await _files.getStorageUsage();
      if (mounted && scan == _scan) setState(() => _usage = usage);
    } catch (_) {
      if (!mounted || scan != _scan) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _clear() async {
    final bytes = _usage?['cache'] ?? 0;
    if (_clearing || bytes == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('清理缓存？'),
        content: Text(
          '将移除 ${_files.formatFileSize(bytes)} 临时文件和下载进度。\n账本、原件、待导入文件和已安装模型会保留。',
        ),
        actions: [
          HyperAction(
            tone: HyperTone.secondary,
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清理缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      final result = await _files.clearCache();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      if (result.failed > 0) {
        AppNotice.warning(
          context,
          '已清理 ${result.deleted} 个文件，${result.failed} 项未清理',
        );
      } else {
        AppNotice.success(
          context,
          result.deleted == 0 ? '暂无可清理的文件' : '已清理 ${result.deleted} 个文件',
        );
      }
    } catch (_) {
      if (mounted) {
        AppNotice.error(context, '缓存清理失败');
        await _load();
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final usage = _usage;
    final empty = (usage?['cache'] ?? 0) == 0;
    return PreferencePage(
      title: '存储管理',
      tint: const Color(0xFF72CFFE),
      onRefresh: _load,
      children: [
        AppCard(
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (usage != null)
                _usagePanel(usage)
              else if (!_failed)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 60),
                  child: Center(child: HyperProgress()),
                ),
              if (_failed)
                EmptyState(
                  isCompact: true,
                  icon: Icons.error_outline,
                  title: usage == null ? '无法读取存储占用' : '刷新失败，显示上次结果',
                  actionLabel: '重试',
                  onAction: _load,
                )
              else if (usage != null) ...[
                const SizedBox(height: 18),
                HyperAction(
                  onPressed: _clearing || empty ? null : _clear,
                  icon: _clearing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: HyperProgress(),
                        )
                      : null,
                  child: Text(
                    _clearing
                        ? '清理中…'
                        : empty
                        ? '暂无缓存'
                        : '清理缓存',
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        AppCard(
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: HyperPreference(
            leading: const FeatureIcon(
              Icons.cleaning_services_outlined,
              color: FeatureIcon.orange,
            ),
            title: const Text('数据清理'),
            trailing: const HyperIcon(Icons.chevron_right_rounded),
            onTap: _clearing
                ? null
                : () async {
                    await context.push('/settings/cleanup');
                    if (mounted) await _load();
                  },
          ),
        ),
      ],
    );
  }

  Widget _usagePanel(Map<String, int> usage) => LayoutBuilder(
    builder: (context, box) {
      final scaled = MediaQuery.textScalerOf(context).scale(14);
      final width = box.maxWidth;
      final stacked = width < 156 + scaled * 13;
      final diameter = stacked
          ? math.min(width, 180.0)
          : math.min(width * .42, 200.0);
      final chart = StorageRingChart(storageData: usage, size: diameter);
      final legend = StorageLegend(storageData: usage);
      if (stacked) {
        return Column(children: [chart, const SizedBox(height: 16), legend]);
      }
      return Row(
        children: [
          chart,
          const SizedBox(width: 22),
          Expanded(child: legend),
        ],
      );
    },
  );
}
