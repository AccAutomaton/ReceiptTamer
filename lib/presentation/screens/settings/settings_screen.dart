import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/update_preferences.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';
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
          '日志已导出：$exportedPath',
          duration: const Duration(seconds: 4),
          actionLabel: '查看',
          onAction: () {
            if (!mounted) return;
            // Open saved files screen in logs directory
            showSavedFilesScreen(context, initialSubDir: LogConfig.logDirName);
          },
        );
      } else {
        AppNotice.error(
          context,
          '日志导出失败',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingLogs = false);
      }
    }
  }

  Future<void> _loadCurrentVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _currentVersion = packageInfo.version;
      });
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
        AppNotice.error(
          context,
          _updateFailureMessage(response.errorMessage),
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
      }
    }
  }

  String _updateFailureMessage(String? errorMessage) {
    if (errorMessage == 'RATE_LIMITED') {
      return 'GitHub 请求受限，请前往项目页面查看最新版本';
    }

    final normalized = errorMessage?.toLowerCase() ?? '';
    final isNetworkFailure = const [
      'socketexception',
      'clientexception',
      'failed host lookup',
      'connection refused',
      'connection reset',
      'network is unreachable',
      'timed out',
      'timeout',
    ].any(normalized.contains);

    if (isNetworkFailure) {
      return '网络连接失败，请检查网络后重试';
    }
    if (normalized.startsWith('server returned')) {
      return 'GitHub 服务暂时不可用，请稍后重试';
    }
    return '检查更新失败，请稍后重试';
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

  Future<void> _launchGitHubUrl(BuildContext context) async {
    final uri = Uri.parse('https://github.com/AccAutomaton/ReceiptTamer');
    try {
      // 先尝试用外部应用（如 GitHub App）打开
      if (await canLaunchUrl(uri)) {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        // 如果外部应用打开失败，回退到浏览器
        if (!launched) {
          await launchUrl(uri, mode: LaunchMode.platformDefault);
        }
      } else {
        // 无法用外部应用打开，直接用浏览器
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (_) {
      if (context.mounted) {
        AppNotice.error(
          context,
          '打开链接失败，请重试',
          duration: const Duration(seconds: 4),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return GlassPageScaffold(
      appBar: HyperBar(title: const Text('设置')),
      body: ScrollEdgeFog(
        topHeight: 16,
        bottomHeight: 34,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            // 应用信息头部
            _buildAppHeader(context, theme),

            _buildSection(context, '模型与数据', [
              _buildListTile(
                context,
                icon: Icons.tune_outlined,
                color: FeatureIcon.indigo,
                title: '模型管理',
                hint: '本地识别、模型供应商和用量',
                onTap: () => context.push('/settings/model-management'),
              ),
              _buildListTile(
                context,
                icon: Icons.storage_outlined,
                color: FeatureIcon.blue,
                title: '存储管理',
                hint: '存储占用、缓存与数据',
                onTap: () => context.push('/settings/storage'),
              ),
              _buildListTile(
                context,
                icon: Icons.backup_outlined,
                color: FeatureIcon.jade,
                title: '备份与还原',
                hint: '备份或恢复应用数据',
                onTap: () => showBackupDialog(context),
              ),
              _buildListTile(
                context,
                icon: Icons.cleaning_services_outlined,
                color: FeatureIcon.orange,
                title: '数据清理',
                hint: '清理订单或发票',
                onTap: () => context.push('/settings/cleanup'),
              ),
            ]),

            const SizedBox(height: 14),

            _buildSection(context, '应用信息', [
              _buildListTile(
                context,
                icon: Icons.privacy_tip_outlined,
                color: FeatureIcon.jade,
                title: '隐私政策',
                onTap: () => _navigateToInfo(context, 'privacy'),
              ),
              _buildListTile(
                context,
                icon: Icons.code_outlined,
                color: FeatureIcon.slate,
                title: '开源信息',
                onTap: () => _navigateToInfo(context, 'opensource'),
              ),
              _buildListTile(
                context,
                icon: Icons.history_outlined,
                color: FeatureIcon.blue,
                title: '更新历史',
                onTap: () => context.push('/settings/release-history'),
              ),
            ]),

            const SizedBox(height: 32),

            // 底部版权信息
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                children: [
                  Text(
                    'Copyright 2026 acautomaton.com. All rights reserved.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Powered By Codex With GPT-5.6',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  // GitHub 链接按钮
                  HyperPress(
                    onTap: () => _launchGitHubUrl(context),
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FaIcon(
                            FontAwesomeIcons.github,
                            size: 20,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'View On GitHub',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppHeader(BuildContext context, ThemeData theme) {
    final identity = Row(
      children: [
        GestureDetector(
          onTap: _handleLogoTap,
          child: const ReceiptIcon(size: 56),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(AppConstants.appName, style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(
                '版本 ${_currentVersion.isNotEmpty ? _currentVersion : '...'}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
    final update = HyperAction(
      tone: HyperTone.text,
      onPressed: _isCheckingUpdate ? null : _checkUpdate,
      icon: _isCheckingUpdate
          ? const SizedBox.square(
              dimension: 18,
              child: HyperProgress(strokeWidth: 2),
            )
          : const HyperIcon(Icons.refresh_rounded, size: 17),
      backgroundColor: theme.colorScheme.primaryContainer,
      textStyle: theme.textTheme.labelMedium,
      minimumSize: const Size(48, 36),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(_isCheckingUpdate ? '检查中…' : '检查更新'),
    );
    return AppCard(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(8, 16, 16, 16),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final compact =
              bounds.maxWidth / AppTypography.accessibilityScaleOf(context) <
              315;
          if (compact) {
            return Column(
              children: [identity, const SizedBox(height: 8), update],
            );
          }
          return Row(
            children: [
              Expanded(child: identity),
              const SizedBox(width: 6),
              update,
            ],
          );
        },
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    String title,
    List<Widget> children,
  ) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Text(
              title,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        AppCard(
          semanticContainer: false,
          padding: const EdgeInsets.symmetric(vertical: 4),
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final tile in children) ...[
                if (tile != children.first)
                  const Divider(indent: 64, endIndent: 16),
                tile,
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildListTile(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    String? hint,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final tile = HyperPreference(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: FeatureIcon(icon, color: color),
      title: Text(title, style: theme.textTheme.bodyLarge),
      trailing:
          trailing ??
          (onTap != null
              ? HyperIcon(
                  Icons.chevron_right_rounded,
                  color: colorScheme.outline,
                  size: 21,
                )
              : null),
      onTap: onTap,
    );
    return hint == null ? tile : Tooltip(message: hint, child: tile);
  }
}
