import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/data/services/update_preferences.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_input.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/preference_page.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/presentation/utils/project_links.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/update_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/settings/backup_dialog.dart';

/// 设置页面
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  final UpdateService _updateService = UpdateService();
  final _inbox = ShareHandlerService();
  bool _savingShare = false;
  bool _isCheckingUpdate = false;
  String _currentVersion = '';

  /// Path of the downloaded APK file (for cleanup after install)
  String? _downloadedApkPath;

  /// Logo tap tracking for log export
  int _logoTapCount = 0;
  DateTime? _lastLogoTapTime;
  bool _isExportingLogs = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadCurrentVersion();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updateService.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Clean up APK file after returning from installation
      _cleanupApkAfterInstall();
    }
  }

  /// Clean up downloaded APK file after installation
  Future<void> _cleanupApkAfterInstall() async {
    final apkPath = _downloadedApkPath;
    _downloadedApkPath = null; // 先清空避免重复清理
    if (apkPath != null) {
      await _updateService.cleanupPendingApk();
    }
  }

  /// Handle logo tap for log export (tap 10 times within 500ms each)
  void _handleLogoTap() {
    final now = DateTime.now();

    // Reset if too long since last tap
    if (_lastLogoTapTime != null &&
        now.difference(_lastLogoTapTime!).inMilliseconds >
            LogConfig.tapTimeoutMs) {
      _logoTapCount = 0;
    }

    _lastLogoTapTime = now;
    _logoTapCount++;

    if (_logoTapCount >= LogConfig.tapCountToTrigger) {
      _logoTapCount = 0;
      _exportLogs();
    }
  }

  /// Export logs to Download directory
  Future<void> _exportLogs() async {
    if (_isExportingLogs) return;

    setState(() => _isExportingLogs = true);

    try {
      logService.i(LogConfig.moduleUi, '用户触发导出日志');

      final exportedPath = await logService.exportLogs();

      if (!mounted) return;

      if (exportedPath != null) {
        AppNotice.success(
          context,
          '日志已导出',
          duration: const Duration(seconds: 4),
          actionLabel: '查看',
          onAction: () {
            if (!mounted) return;
            // Open saved files screen in logs directory
            showSavedFilesScreen(context, initialSubDir: LogConfig.logDirName);
          },
        );
      } else {
        AppNotice.error(context, '日志导出失败');
      }
    } catch (_) {
      if (mounted) AppNotice.error(context, '日志导出失败');
    } finally {
      if (mounted) {
        setState(() => _isExportingLogs = false);
      }
    }
  }

  Future<void> _setShareDefault(bool value) async {
    if (_savingShare || value == _inbox.preferAssistant.value) return;
    setState(() => _savingShare = true);
    final saved = await _inbox.setPreferAssistant(value);
    if (!mounted) return;
    setState(() => _savingShare = false);
    if (!saved) AppNotice.warning(context, '未能保存分享默认方式，请重试');
  }

  Future<void> _loadCurrentVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _currentVersion = packageInfo.version);
    } catch (_) {
      if (mounted) setState(() => _currentVersion = '未知');
    }
  }

  Future<void> _checkUpdate() async {
    if (_isCheckingUpdate) return;

    setState(() => _isCheckingUpdate = true);

    try {
      final response = await _updateService.checkForUpdates();

      // Update last check time
      await UpdatePreferences.setLastCheckTime(DateTime.now());

      if (!mounted) return;

      if (response.result == UpdateCheckResult.available &&
          response.latestVersion != null) {
        // Clear ignored version when manually checking
        await UpdatePreferences.clearIgnoredVersion();
        if (!mounted) return;
        UpdateDialog.show(
          context,
          response.latestVersion!,
          updateService: _updateService,
          onApkDownloaded: (apkPath) {
            _downloadedApkPath = apkPath;
          },
        );
      } else if (response.result == UpdateCheckResult.notAvailable) {
        AppNotice.info(context, '已是最新版本', duration: const Duration(seconds: 4));
      } else {
        AppNotice.warning(
          context,
          updateFailureMessage(response.errorMessage),
          actionLabel: '查看发布页',
          onAction: () => openProjectPage(context, releases: true),
        );
      }
    } catch (_) {
      if (mounted) AppNotice.error(context, '检查更新失败');
    } finally {
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
      }
    }
  }

  void _navigateToInfo(BuildContext context, String type) {
    switch (type) {
      case 'privacy':
        context.push('/settings/privacy');
        break;
      case 'opensource':
        context.push('/settings/open-source');
        break;
      default:
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final short = PreferencePage.isCompact(context);
    return PreferencePage(
      title: '设置',
      children: [
        _identity(theme, short: short),
        SizedBox(height: short ? 6 : 16),
        _caption('模型与数据'),
        _group([
          _row(
            title: '模型管理',
            hint: '本地识别、模型供应商和用量',
            color: FeatureIcon.indigo,
            icon: Icons.memory,
            onTap: () => context.push('/settings/model-management'),
          ),
          _row(
            title: '存储管理',
            hint: '存储占用、缓存与数据',
            icon: Icons.storage_outlined,
            color: FeatureIcon.blue,
            onTap: () => context.push('/settings/storage'),
          ),
          _row(
            title: '备份与还原',
            hint: '备份或恢复应用数据',
            icon: Icons.backup_outlined,
            color: FeatureIcon.jade,
            onTap: () => showBackupDialog(context),
          ),
          _row(
            title: '数据清理',
            hint: '清理订单或发票',
            icon: Icons.cleaning_services_outlined,
            color: FeatureIcon.orange,
            onTap: () => context.push('/settings/cleanup'),
          ),
          ValueListenableBuilder(
            valueListenable: _inbox.preferAssistant,
            builder: _sharePreference,
          ),
        ]),
        const SizedBox(height: 13),
        _caption('应用信息'),
        _group([
          _row(
            title: '隐私政策',
            icon: Icons.privacy_tip_outlined,
            color: FeatureIcon.jade,
            onTap: () => _navigateToInfo(context, 'privacy'),
          ),
          _row(
            title: '开源信息',
            icon: Icons.code_outlined,
            color: FeatureIcon.slate,
            onTap: () => _navigateToInfo(context, 'opensource'),
          ),
          _row(
            title: '更新历史',
            icon: Icons.history_outlined,
            color: FeatureIcon.blue,
            onTap: () => context.push('/settings/release-history'),
          ),
        ]),
        const SizedBox(height: 20),
        Center(
          child: HyperAction(
            tone: HyperTone.text,
            foregroundColor: muted,
            onPressed: () => openProjectPage(context),
            icon: FaIcon(FontAwesomeIcons.github, size: 19, color: muted),
            child: const Text('在 GitHub 上查看'),
          ),
        ),
        DefaultTextStyle(
          style: theme.textTheme.bodySmall!.copyWith(color: muted),
          textAlign: TextAlign.center,
          child: const Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                children: [Text('© 2026 acautomaton.com'), Text('保留所有权利')],
              ),
              SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                children: [Text('协助开发'), Text('Codex · GPT-5.6')],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _identity(ThemeData theme, {required bool short}) {
    final text = theme.textTheme;
    final update = HyperAction(
      tone: HyperTone.secondary,
      onPressed: _isCheckingUpdate ? null : _checkUpdate,
      icon: _isCheckingUpdate
          ? const SizedBox.square(
              dimension: 18,
              child: HyperProgress(strokeWidth: 2),
            )
          : null,
      backgroundColor: AppEntityTokens.fillFor(context).withValues(alpha: .85),
      textStyle: text.labelLarge,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      radius: 24,
      child: Text(_isCheckingUpdate ? '检查中…' : '检查更新'),
    );
    final compact =
        MediaQuery.sizeOf(context).width /
            AppTypography.accessibilityScaleOf(context) <
        347;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        children: [
          Semantics(
            container: true,
            label: 'ReceiptTamer 图标',
            button: true,
            onTap: _handleLogoTap,
            excludeSemantics: true,
            child: HyperPress(
              scale: .95,
              onTap: _handleLogoTap,
              borderRadius: BorderRadius.circular(21),
              child: MiuixSurface(
                cornerRadius: 21,
                color: Colors.white,
                child: ReceiptIcon(
                  size: short ? 52 : 66,
                  color: const Color(0xFF006874),
                ),
              ),
            ),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    AppConstants.appName,
                    maxLines: 1,
                    style: text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '版本 ${_currentVersion.isNotEmpty ? _currentVersion : '…'}',
                  style: text.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (compact) ...[const SizedBox(height: 10), update],
              ],
            ),
          ),
          if (!compact) ...[const SizedBox(width: 8), update],
        ],
      ),
    );
  }

  Widget _caption(String label) => MiuixSmallTitle(
    label,
    textColor: Theme.of(context).colorScheme.onSurfaceVariant,
    insideMargin: const EdgeInsets.fromLTRB(13, 8, 12, 10),
  );

  Widget _sharePreference(BuildContext context, bool assistant, Widget? _) {
    const title = '共享文件接收方式';
    const options = ['手动选择', '助手'];
    final selected = assistant ? 1 : 0;
    final scaler = MediaQuery.textScalerOf(context);
    final mi = MiuixTheme.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    void choose(int index) => _setShareDefault(index == 1);
    Future<void> openAccessibleList() async {
      final index = await showGlassChoiceSheet(
        context: context,
        title: title,
        labels: options,
        selected: selected,
      );
      if (mounted && index != null) choose(index);
    }

    Widget dropdown(BuildContext context, BoxConstraints bounds) {
      // Reserve the longer value, insets, leading icon and arrows in both modes.
      final textWidth =
          title.length * scaler.scale(17) +
          options.first.length * scaler.scale(14);
      final inline = bounds.maxWidth >= textWidth + 36 + 48 + 26;
      // The menu needs only the longer label, side padding and a checkmark.
      final menuWidth = (options.first.length * scaler.scale(16) + 80).clamp(
        144.0,
        288.0,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ClipPath(
          clipper: const ShapeBorderClipper(
            shape: MiuixSquircleBorder(cornerRadius: AppRadii.card - 4),
          ),
          child: MiuixGlassDropdownPreference(
            title: title,
            items: options,
            selectedIndex: selected,
            showValue: inline,
            summary: inline ? null : options[selected],
            enabled: !_savingShare,
            sizing: MiuixGlassPopupSizing(minWidth: 144, maxWidth: menuWidth),
            insideMargin: const EdgeInsets.all(14),
            startAction: const Padding(
              padding: EdgeInsetsDirectional.only(end: 6),
              child: FeatureIcon(Icons.inbox_outlined, color: FeatureIcon.blue),
            ),
            onSelectedIndexChange: choose,
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: title,
      value: options[selected],
      enabled: !_savingShare,
      onTap: _savingShare ? null : openAccessibleList,
      child: MiuixInputHost(
        child: MiuixTheme(
          data: mi.copyWith(
            colors: mi.colors.copy(onSurfaceVariantActions: muted),
            // Miuix gives dropdown titles w500. Match the other w400 rows
            // while keeping the value and the system bold-text adjustment.
            fontWeightAdjustment: mi.fontWeightAdjustment - 100,
            textStyles: mi.textStyles.copy(
              main: mi.textStyles.main.copyWith(
                fontWeight: FontWeight.w500,
                height: 1.32,
              ),
            ),
          ),
          child: LayoutBuilder(builder: dropdown),
        ),
      ),
    );
  }

  Widget _group(List<Widget> children) => AppCard(
    padding: const EdgeInsets.symmetric(vertical: 4),
    margin: EdgeInsets.zero,
    semanticContainer: false,
    child: Column(children: children),
  );

  Widget _row({
    required String title,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    String? hint,
  }) {
    return HyperPreference(
      title: Text(title),
      tooltip: hint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
      leading: FeatureIcon(icon, color: color),
      trailing: const HyperIcon(Icons.chevron_right_rounded, size: 17),
      onTap: onTap,
    );
  }
}
