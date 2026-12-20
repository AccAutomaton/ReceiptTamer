import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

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
              title: const Text('多份附件实时进度'),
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
