import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/intake_request.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

import 'learning_screen.dart';

Future<void> showTaskNotifications(BuildContext context, TaskHub hub) =>
    showGlassContentBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) =>
          ListenableBuilder(listenable: hub, builder: (_, _) => _Settings(hub)),
    );

class _Settings extends StatefulWidget {
  const _Settings(this.hub);
  final TaskHub hub;
  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  bool _busy = false;
  String? _error;

  Future<void> _configure(bool enabled, bool monitor) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.hub.configure(enabled: enabled, monitor: monitor);
    } catch (_) {
      _error = '未能保存通知设置，请稍后重试。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await widget.hub.openNotificationSettings()) {
        _error = '请在系统设置中打开本应用的“助手任务”通知。';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hub = widget.hub;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('进度通知', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            const Text('通知只显示处理状态和数量。不会展示聊天内容、单据原文或金额。'),
            HyperToggleRow(
              contentPadding: EdgeInsets.zero,
              title: const Text('允许进度通知'),
              value: hub.notificationsRequested,
              onChanged: _busy
                  ? null
                  : (value) => _configure(value, value && hub.monitor),
            ),
            if (hub.notificationsBlocked) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  '系统未允许通知。仍可在助手内查看进度。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              HyperAction(
                tone: HyperTone.secondary,
                icon: const HyperIcon(Icons.open_in_new_rounded, size: 18),
                onPressed: _busy ? null : _settings,
                child: const Text('前往通知设置'),
              ),
            ],
            HyperToggleRow(
              contentPadding: EdgeInsets.zero,
              title: const Text('在等待核对时持续关注'),
              value: hub.monitor,
              onChanged: _busy || !hub.enabled
                  ? null
                  : (value) => _configure(true, value),
            ),
            Text(
              '在支持的设备上尝试实时更新，实际显示由系统决定。普通聊天使用常规通知。',
              style: theme.textTheme.bodySmall,
            ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: 12),
            const HyperDivider(),
            HyperPreference(
              contentPadding: EdgeInsets.zero,
              leading: const HyperIcon(Icons.auto_awesome_outlined),
              title: const Text('自动保存与关联'),
              trailing: const HyperIcon(Icons.chevron_right_rounded),
              onTap: _busy ? null : () => openLearning(context),
            ),
            const SizedBox(height: 18),
            HyperAction(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One visible card keeps the composer and conversation within reach. Changing
/// the highlighted batch never replays it or reuses a prior cloud consent.
class TaskPanel extends StatefulWidget {
  const TaskPanel({
    super.key,
    required this.hub,
    required this.selectedId,
    required this.onSelected,
    required this.onResume,
    required this.onNotifications,
  });
  final TaskHub hub;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final ValueChanged<AssistantTask> onResume;
  final VoidCallback? onNotifications;

  @override
  State<TaskPanel> createState() => _TaskPanelState();
}

class _TaskPanelState extends State<TaskPanel> {
  bool _removing = false;

  String _status(AssistantTask task) => switch (task.phase) {
    'waiting' when task.deferredOrders => '待核对订单',
    'waiting' => switch (IntakeRequest(task.request)) {
      IntakeRequest(duplicatesOnly: true) => '查重完成',
      IntakeRequest(previewOnly: true) => '预览就绪',
      IntakeRequest(onlyInvoices: true) => '待核对发票',
      _ => '待核对',
    },
    'stopped' => '已中断',
    'failed' => '处理失败',
    'reading' => '本机识别中',
    'checking' => '正在查重',
    _ => '准备中',
  };

  String _title(AssistantTask task) => task.files.isEmpty
      ? '单据批次'
      : task.files.length == 1
      ? task.files.first.name
      : '${task.files.first.name} 等 ${task.files.length} 份';

  String _time(BuildContext context, AssistantTask task) {
    final date = task.updatedAt;
    return '${DateFormatter.formatStorage(date)}  ${TimeOfDay.fromDateTime(date).format(context)}';
  }

  Future<void> _choose(String selected) async {
    final hub = widget.hub;
    final id = await showGlassContentBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ListenableBuilder(
          listenable: hub,
          builder: (_, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            children: [
              Text('选择批次', style: Theme.of(sheet).textTheme.titleLarge),
              for (final task in hub.pending)
                HyperPreference(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  selected: selected == task.id,
                  title: Text(_title(task)),
                  trailing: selected == task.id
                      ? HyperIcon(
                          Icons.check_rounded,
                          color: Theme.of(sheet).colorScheme.primary,
                        )
                      : null,
                  detail: Text('${_status(task)} · ${_time(sheet, task)}'),
                  onTap: () => Navigator.pop(sheet, task.id),
                ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => Navigator.pop(sheet),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && id != null) widget.onSelected(id);
  }

  Future<void> _remove(AssistantTask task) async {
    if (_removing) return;
    setState(() => _removing = true);
    try {
      final confirmed = await showGlassContentBottomSheet<bool>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('移除这个批次？', style: Theme.of(sheet).textTheme.titleLarge),
                const SizedBox(height: 12),
                Text(_title(task)),
                const SizedBox(height: 8),
                const Text('将删除本批草稿和本机暂存副本，无法继续核对。原件和已入账的记录会保留。'),
                const SizedBox(height: 18),
                HyperAction(
                  onPressed: () => Navigator.pop(sheet, true),
                  child: const Text('确认移除'),
                ),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => Navigator.pop(sheet),
                  child: const Text('取消'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || confirmed != true) return;
      final hub = widget.hub;
      if (hub.isRunning(task.id) ||
          !hub.pending.any(
            (e) => e.id == task.id && e.generation == task.generation,
          )) {
        AppNotice.info(context, '批次已变化，请重新核对。');
        return;
      }
      await hub.remove(task);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '未能移除批次，请稍后重试。');
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = widget.hub;
    final tasks = hub.pending;
    if (tasks.isEmpty) return const SizedBox.shrink();
    final task =
        tasks.where((e) => e.id == widget.selectedId).firstOrNull ??
        tasks.first;
    final focused = task.id == widget.selectedId;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final running = hub.isRunning(task.id);
    final total = task.files.length;
    final progress = running && total > 0;
    final state = _status(task);
    final action = running
        ? '查看进度'
        : task.phase != 'waiting'
        ? '恢复处理'
        : task.deferredOrders
        ? '核对订单'
        : switch (IntakeRequest(task.request)) {
            IntakeRequest(duplicatesOnly: true) => '查看结果',
            IntakeRequest(previewOnly: true) => '查看预览',
            _ => '继续核对',
          };
    return Semantics(
      container: true,
      selected: focused,
      liveRegion: true,
      child: AppCard(
        key: ValueKey(task.id),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
        backgroundColor: focused
            ? colors.primary.withValues(alpha: .075)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    progress ? '$state · ${task.done}/$total' : state,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                ),
                HyperIconAction(
                  tooltip: '自动保存与关联',
                  onPressed: () => openLearning(context),
                  icon: const HyperIcon(Icons.tune_rounded),
                ),
                if (widget.onNotifications != null)
                  HyperIconAction(
                    tooltip: '进度通知设置',
                    onPressed: widget.onNotifications,
                    icon: HyperIcon(
                      hub.enabled
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_outlined,
                    ),
                  ),
              ],
            ),
            Text(_title(task), maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(_time(context, task), style: theme.textTheme.bodySmall),
            if (progress)
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 8, bottom: 4),
                child: HyperProgress.line(
                  value: (task.done / total).clamp(0, 1),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (tasks.length > 1)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: _removing ? null : () => _choose(task.id),
                    child: Text('共 ${tasks.length} 批'),
                  ),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: _removing
                      ? null
                      : running
                      ? () => hub.stop(task.id)
                      : () => _remove(task),
                  child: Text(running ? '停止' : '移除'),
                ),
                HyperAction(
                  tone: HyperTone.secondary,
                  onPressed: _removing ? null : () => widget.onResume(task),
                  child: Text(action),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
