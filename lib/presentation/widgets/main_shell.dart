import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/data/services/update_preferences.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/liquid_glass_background.dart';
import 'package:receipt_tamer/presentation/widgets/common/update_dialog.dart';

enum MainShellBackDecision { showPrompt, exit }

/// Keeps Android BACK handling deterministic and independently testable.
@visibleForTesting
class MainShellBackExitGuard {
  MainShellBackExitGuard({this.window = const Duration(seconds: 2)});

  final Duration window;
  DateTime? _lastPressedAt;

  MainShellBackDecision register(DateTime now) {
    final lastPressedAt = _lastPressedAt;
    if (lastPressedAt == null ||
        now.isBefore(lastPressedAt) ||
        now.difference(lastPressedAt) > window) {
      _lastPressedAt = now;
      return MainShellBackDecision.showPrompt;
    }

    _lastPressedAt = null;
    return MainShellBackDecision.exit;
  }

  void reset() => _lastPressedAt = null;
}

/// Shell widget that provides bottom navigation bar
class MainShell extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const MainShell({super.key, required this.navigationShell});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  final MainShellBackExitGuard _backExitGuard = MainShellBackExitGuard();
  bool _updateChecked = false;

  final UpdateService _updateService = UpdateService();

  /// Path of the downloaded APK file (for cleanup after install)
  String? _downloadedApkPath;

  AppNoticeHandle? _exitNotice;

  void _resetBackGuard() {
    _backExitGuard.reset();
    _exitNotice?.dismiss();
    _exitNotice = null;
  }

  void _onDestinationSelected(int index) {
    _resetBackGuard();
    final reselected = index == widget.navigationShell.currentIndex;
    // Keep the draft and cursor in place on repeated assistant taps.
    if (reselected && index == MainDestination.assistant.index) return;
    if (!reselected) AppNotice.dismissPassive();
    FocusManager.instance.primaryFocus?.unfocus();
    widget.navigationShell.goBranch(index, initialLocation: reselected);
  }

  /// Routes above the shell pop normally. At a root, dismiss the keyboard
  /// first so editing text can never count towards the double-BACK exit.
  void _handleBackPress() {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      _resetBackGuard();
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    switch (_backExitGuard.register(DateTime.now())) {
      case MainShellBackDecision.showPrompt:
        _exitNotice = AppNotice.info(
          context,
          '再次返回回到桌面',
          duration: const Duration(seconds: 2),
        );
        return;
      case MainShellBackDecision.exit:
        SystemNavigator.pop();
        return;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Clean up an installer APK left by a process-replacing app update.
    _updateService.cleanupPendingApk();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _resetBackGuard();
    }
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Auto check for updates once
    _autoCheckForUpdates();
  }

  /// Auto check for updates silently (once per 12 hours)
  Future<void> _autoCheckForUpdates() async {
    if (_updateChecked) return;
    _updateChecked = true;

    try {
      // Check if enough time has passed
      final shouldCheck = await UpdatePreferences.shouldCheckForUpdate();
      if (!shouldCheck) return;

      // Check for updates
      final response = await _updateService.checkForUpdates();

      // Update last check time
      await UpdatePreferences.setLastCheckTime(DateTime.now());

      if (!mounted) return;

      // If update available and not ignored, show dialog
      if (response.result == UpdateCheckResult.available &&
          response.latestVersion != null) {
        final isIgnored = await UpdatePreferences.isVersionIgnored(
          response.latestVersion!.version,
        );
        if (!isIgnored && mounted) {
          UpdateDialog.show(
            context,
            response.latestVersion!,
            updateService: _updateService,
            onApkDownloaded: (apkPath) {
              _downloadedApkPath = apkPath;
            },
          );
        }
      }
      // All other cases (no update, error, rate limited) are silent
    } catch (e) {
      // Silently ignore any errors during auto update check
      // User will not be notified of any errors
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updateService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackPress();
      },
      child: MainShellLayout(
        selectedIndex: widget.navigationShell.currentIndex,
        onDestinationSelected: _onDestinationSelected,
        child: widget.navigationShell,
      ),
    );
  }
}

/// Keep the feed and the floating navigation in a single composition. The
/// active branch owns its keyboard insets and its final scroll clearance.
class MainShellLayout extends StatelessWidget {
  const MainShellLayout({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.child,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final showNavigation = MediaQuery.viewInsetsOf(context).bottom == 0;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(child: LiquidGlassBackground(child: child)),
          if (showNavigation)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: GlassNavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
              ),
            ),
        ],
      ),
    );
  }
}
