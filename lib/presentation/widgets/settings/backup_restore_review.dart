import 'package:material_ui/material_ui.dart';

import '../../../core/utils/date_formatter.dart';
import '../../../data/models/backup_metadata.dart';
import '../../../data/services/backup_service.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_divider.dart';
import '../common/feature_icon.dart';
import '../common/glass_alert_dialog.dart';
import '../common/glass_bottom_sheet.dart';

/// The same validated file stays selected while the user compares modes.
class BackupRestoreReview extends StatefulWidget {
  const BackupRestoreReview({
    super.key,
    required this.fileName,
    required this.metadata,
    required this.versionWarning,
    required this.appVersion,
    required this.databaseVersion,
    required this.onCancel,
    required this.onRestore,
    this.onOpen,
  });

  final String fileName;
  final BackupMetadata metadata;
  final bool versionWarning;
  final String appVersion;
  final int databaseVersion;
  final VoidCallback onCancel;
  final ValueChanged<RestoreMode> onRestore;
  final VoidCallback? onOpen;

  @override
  State<BackupRestoreReview> createState() => _BackupRestoreReviewState();
}

class _BackupRestoreReviewState extends State<BackupRestoreReview> {
  late bool _warning = widget.versionWarning;
  RestoreMode? _mode;

  void _back() {
    if (_mode == null) {
      widget.onCancel();
    } else {
      setState(() => _mode = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = widget.metadata;
    final mode = _mode;
    final replace = mode == RestoreMode.overwrite;
    final date = DateTime.tryParse(info.backupTime)?.toLocal();
    final title = _warning
        ? '备份版本不同'
        : switch (mode) {
            null => '选择还原方式',
            RestoreMode.overwrite => '替换当前账本？',
            RestoreMode.incremental => '合并到当前账本？',
          };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: GlassAlertDialog(
        key: ValueKey(title),
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              date == null
                  ? info.backupTime
                  : DateFormatter.formatDisplayWithTime(date),
              style: theme.textTheme.titleMedium,
            ),
            Text(
              widget.fileName,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 3,
              children: [
                Text('${info.orderCount} 笔订单'),
                Text('${info.invoiceCount} 张发票'),
                Text('${info.imageCount} 张图片'),
                Text('${info.pdfCount} 份 PDF'),
              ],
            ),
            const SizedBox(height: 14),
            const HyperDivider(),
            if (_warning) ...[
              const SizedBox(height: 12),
              Text('备份版本 ${info.appVersion} · 数据库 ${info.databaseVersion}'),
              Text('当前版本 ${widget.appVersion} · 数据库 ${widget.databaseVersion}'),
              const SizedBox(height: 10),
              Text(
                '版本差异可能导致数据不兼容，建议先备份当前账本。',
                style: TextStyle(color: colors.error),
              ),
            ] else if (mode == null) ...[
              GlassActionTile(
                title: '增量还原',
                icon: Icons.merge,
                onTap: () => setState(() => _mode = RestoreMode.incremental),
              ),
              GlassActionTile(
                title: '覆盖还原',
                icon: Icons.restore,
                color: FeatureIcon.orange,
                onTap: () => setState(() => _mode = RestoreMode.overwrite),
              ),
              if (widget.onOpen case final open?)
                GlassActionTile(
                  title: '用其他应用打开',
                  icon: Icons.open_in_new,
                  color: FeatureIcon.jade,
                  onTap: open,
                ),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                replace ? '当前账本和附件将被备份中的内容替换。' : '保留当前记录，合并备份中的订单、发票和附件。',
                style: replace ? TextStyle(color: colors.error) : null,
              ),
              const SizedBox(height: 8),
              Text(
                replace
                    ? '本机聊天记录、聊天附件、助手偏好和撤销记录将被清除，无法从备份找回。'
                    : '保留聊天记录、聊天附件和助手偏好。新增单据或关联后将清除助手上下文，原有撤销记录失效。',
              ),
            ],
          ],
        ),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: _back,
            child: Text(mode == null ? '取消' : '返回'),
          ),
          if (_warning)
            HyperAction(
              onPressed: () => setState(() => _warning = false),
              child: const Text('继续还原'),
            )
          else if (mode != null)
            HyperAction(
              backgroundColor: replace ? colors.error : null,
              foregroundColor: replace ? colors.onError : null,
              onPressed: () => widget.onRestore(mode),
              child: Text(replace ? '覆盖还原' : '增量还原'),
            ),
        ],
      ),
    );
  }
}
