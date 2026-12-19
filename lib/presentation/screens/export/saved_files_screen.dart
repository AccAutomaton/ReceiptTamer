import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';

import '../../../core/services/log_config.dart';
import '../../../core/services/log_service.dart';
import '../../../data/services/archived_meal_details.dart';
import '../../../data/services/file_service.dart';
import '../../widgets/invoice/invoice_image_preview.dart';
import 'meal_details_preview_screen.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/settings/backup_dialog.dart';

/// Saved file item model
class SavedFile {
  final String name;
  final String path;
  final int size;
  final int date;
  final String uri;

  SavedFile({
    required this.name,
    required this.path,
    required this.size,
    required this.date,
    required this.uri,
  });

  factory SavedFile.fromMap(Map<String, dynamic> map) {
    return SavedFile(
      name: map['name'] as String,
      path: map['path'] as String,
      size: map['size'] as int,
      date: map['date'] as int,
      uri: map['uri'] as String,
    );
  }

  DateTime get dateTime => DateTime.fromMillisecondsSinceEpoch(date);

  String get formattedSize {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Saved directory model
class SavedDirectory {
  final String name;
  final String path;

  SavedDirectory({required this.name, required this.path});

  factory SavedDirectory.fromMap(Map<String, dynamic> map) {
    return SavedDirectory(
      name: map['name'] as String,
      path: map['path'] as String,
    );
  }
}

/// Screen to browse saved files in Download/ReceiptTamer
class SavedFilesScreen extends StatefulWidget {
  /// Initial sub-directory to display (e.g., "materials/20260331")
  final String initialSubDir;

  const SavedFilesScreen({super.key, this.initialSubDir = ''});

  @override
  State<SavedFilesScreen> createState() => _SavedFilesScreenState();
}

class _SavedFilesScreenState extends State<SavedFilesScreen> {
  final FileService _fileService = FileService();
  List<SavedDirectory> _directories = [];
  List<SavedFile> _files = [];
  bool _isLoading = true;
  String _currentPath = '';
  String _currentDisplayPath = '';
  bool _details = false;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialSubDir;
    _loadContent();
  }

  int _generation = 0;
  bool _failed = false;

  Future<void> _loadContent({bool refresh = false}) async {
    final request = ++_generation;
    final path = _currentPath;
    setState(() {
      _isLoading = !refresh;
      _failed = false;
    });
    try {
      final (directories, files, display) = await (
        _loadDirectories(path),
        _loadFiles(path),
        _fileService.getDownloadDirectoryPath(subDir: path),
      ).wait;
      if (!mounted || request != _generation) return;
      setState(() {
        _directories = directories;
        _files = files;
        _currentDisplayPath = display ?? '';
        _isLoading = false;
      });
    } catch (error, trace) {
      logService.e(LogConfig.moduleUi, '加载内容失败', error, trace);
      if (!mounted || request != _generation) return;
      setState(() {
        _isLoading = false;
        _failed = true;
      });
    }
  }

  String? _opening;

  Future<void> _openExternally(DownloadedFileReference file) async {
    final opened = await _fileService.openDownloadedFile(file);
    if (!opened && mounted) AppNotice.error(context, '暂时无法用其他应用打开');
  }

  Future<void> _open(SavedFile file) async {
    if (_opening != null) return;
    final reference = DownloadedFileReference(
      name: file.name,
      uri: file.uri,
      path: file.path,
    );
    final source = (subDir: _currentPath, file: reference);
    final group = _currentPath.split('/').first;
    final ext = file.name.split('.').last.toLowerCase();
    if (group == 'backup' && ext == 'zip') {
      await showBackupDialog(context, source: source);
      return;
    }
    if (group != 'materials' || !const {'pdf', 'xlsx'}.contains(ext)) {
      await _openExternally(reference);
      return;
    }

    final generation = _generation;
    bool active() =>
        generation == _generation && ModalRoute.of(context)?.isCurrent == true;
    setState(() => _opening = file.uri);
    String? staged;
    bool presented = false;
    try {
      staged = await _fileService.stageSavedDocument(source);
      if (!mounted || !active()) return;
      if (staged == null) {
        AppNotice.error(
          context,
          '文件可能已被移动',
          actionLabel: '刷新',
          onAction: _loadContent,
        );
        return;
      }

      void open() => _openExternally(reference);
      void share() => _shareFile(file);
      final page = ext == 'xlsx'
          ? MealDetailsPreviewScreen(
              sheet: await ArchivedMealDetails.read(staged),
              onOpen: open,
              onShare: share,
            )
          : FullScreenPdfPreview(
              filePath: staged,
              onOpen: open,
              onShare: share,
            );
      if (!mounted || !active()) return;
      final route = MaterialPageRoute<void>(builder: (_) => page);
      setState(() => _opening = null);
      final shown = Navigator.of(context).push<void>(route);
      presented = true;
      await shown;
      await route.completed;
    } catch (_) {
      if (mounted && active()) {
        AppNotice.error(
          context,
          '无法预览这份文件',
          actionLabel: '其他应用打开',
          onAction: () => _openExternally(reference),
        );
      }
    } finally {
      if (staged != null) await _fileService.deleteTempFile(staged);
      if (!presented && mounted && _opening == file.uri) {
        setState(() => _opening = null);
      }
    }
  }

  Future<List<SavedDirectory>> _loadDirectories(String parentDir) async {
    final dirs = await _fileService.listSubDirectories(parentDir: parentDir);
    return dirs.map((d) => SavedDirectory.fromMap(d)).toList();
  }

  Future<List<SavedFile>> _loadFiles(String subDir) async {
    final files = await _fileService.listFilesInDirectory(subDir: subDir);
    return files.map((f) => SavedFile.fromMap(f)).toList();
  }

  void _navigateToDirectory(SavedDirectory dir) {
    setState(() {
      _currentPath = dir.path;
    });
    _loadContent();
  }

  void _navigateUp() {
    if (_currentPath.isEmpty) return;

    // Go up one level
    final parts = _currentPath.split('/');
    if (parts.length > 1) {
      setState(() {
        _currentPath = parts.sublist(0, parts.length - 1).join('/');
      });
    } else {
      setState(() {
        _currentPath = '';
      });
    }
    _loadContent();
  }

  Future<void> _shareFile(SavedFile file) async {
    final mimeType = _fileService.getMimeType(file.name);
    final success = await _fileService.shareFile(file.uri, file.name, mimeType);
    if (!success && mounted) {
      AppNotice.error(context, '分享失败', duration: const Duration(seconds: 4));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GlassPageScaffold(
      appBar: HyperBar(
        title: Text(_getAppBarTitle()),
        actions: [
          HyperIconAction(
            tooltip: '在文件管理器中打开',
            icon: const HyperIcon(Icons.folder_open_outlined),
            onPressed: () async {
              final opened = await _fileService.openFileManager(
                subDir: _currentPath,
              );
              if (!opened && mounted) {
                AppNotice.error(this.context, '无法打开文件管理器');
              }
            },
          ),
          if (_currentPath.isNotEmpty)
            HyperIconAction(
              icon: const HyperIcon(Icons.arrow_upward),
              onPressed: _navigateUp,
              tooltip: '返回上一级',
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: HyperProgress())
          : _buildContent(theme),
    );
  }

  String _getAppBarTitle() {
    if (_currentPath.isEmpty) {
      return '导出的文件';
    }

    // Extract the deepest directory name
    final parts = _currentPath.split('/');
    final lastPart = parts.last;

    // Format date directory name (YYYYMMDD -> YYYY年MM月DD日)
    if (lastPart.length == 8 && int.tryParse(lastPart) != null) {
      final year = lastPart.substring(0, 4);
      final month = lastPart.substring(4, 6);
      final day = lastPart.substring(6, 8);
      return '$year年$month月$day日';
    }

    // Translate known directory names
    switch (lastPart) {
      case 'materials':
        return '报销材料';
      case 'backup':
        return '备份数据';
      default:
        return lastPart;
    }
  }

  Widget _buildContent(ThemeData theme) {
    if (_failed) {
      return Center(
        child: SingleChildScrollView(
          child: EmptyState(
            icon: Icons.error_outline,
            title: '无法读取目录',
            actionLabel: '重试',
            actionIcon: Icons.refresh,
            onAction: _loadContent,
          ),
        ),
      );
    }
    final count = _directories.length + _files.length;
    return HyperRefresh(
      onRefresh: () => _loadContent(refresh: true),
      child: CustomScrollView(
        key: ValueKey(_currentPath),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_currentDisplayPath.isNotEmpty)
            SliverToBoxAdapter(
              child: HyperDisclosure(
                key: ValueKey(_currentDisplayPath),
                initiallyExpanded: _details,
                onExpansionChanged: (expanded) =>
                    setState(() => _details = expanded),
                title: Text(
                  '文件详情',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                tilePadding: const EdgeInsets.symmetric(horizontal: 22),
                childrenPadding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
                children: [
                  SelectableText(
                    _currentDisplayPath,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          if (count == 0)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: SafeArea(
                top: false,
                child: EmptyState(
                  icon: Icons.folder_off_outlined,
                  title: '暂无文件',
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              sliver: SliverList.builder(
                itemCount: count,
                itemBuilder: (context, index) => AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: index < _directories.length
                      ? _buildDirectoryItem(_directories[index])
                      : _buildFileItem(
                          _files[index - _directories.length],
                          theme,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDirectoryItem(SavedDirectory dir) {
    // Format directory name for display
    String displayName = dir.name;

    // Format date directory (YYYYMMDD -> YYYY年MM月DD日)
    if (dir.name.length == 8 && int.tryParse(dir.name) != null) {
      final year = dir.name.substring(0, 4);
      final month = dir.name.substring(4, 6);
      final day = dir.name.substring(6, 8);
      displayName = '$year年$month月$day日';
    }

    return HyperPreference(
      leading: const FeatureIcon(Icons.folder, color: FeatureIcon.orange),
      title: Text(displayName),
      trailing: const HyperIcon(Icons.chevron_right),
      onTap: () => _navigateToDirectory(dir),
    );
  }

  // Only abbreviate names generated by this app. The original name is
  // available to accessibility services and in the expanded view.
  static final _reportName = RegExp(
    r'^(?:(用餐明细|用餐证明|发票)_\d{8}_\d{4}|ReceiptTamer_Backup_\d{4}-\d{2}-\d{2})( \(\d+\))?\.(?:pdf|xlsx|zip)$',
  );

  Widget _buildFileItem(SavedFile file, ThemeData theme) {
    final generated = !_details && _currentDisplayPath.isNotEmpty
        ? _reportName.firstMatch(file.name)
        : null;
    final title = generated == null
        ? file.name
        : '${generated[1] ?? '账本备份'}${generated[2] ?? ''}';
    final stamp = _formatDate(file.dateTime);
    final dated =
        generated != null &&
        _currentPath.split('/').last ==
            stamp.substring(0, 10).replaceAll('/', '');
    final compact =
        MediaQuery.sizeOf(context).width <
        230 + 11 * MediaQuery.textScalerOf(context).scale(14);
    final full = compact && generated == null;
    final glyph = _opening == file.uri
        ? const SizedBox.square(
            dimension: 32,
            child: HyperProgress(semanticsLabel: '正在读取文件'),
          )
        : switch (file.name.split('.').last.toLowerCase()) {
            'pdf' => const DocumentGlyph(color: Color(0xFFEE5140)),
            'xlsx' || 'xls' => const DocumentGlyph(
              color: FeatureIcon.jade,
              format: 'XLS',
            ),
            'zip' => const DocumentGlyph(
              color: FeatureIcon.orange,
              format: 'ZIP',
            ),
            'jpg' ||
            'jpeg' ||
            'png' => const FeatureIcon(Icons.image, color: FeatureIcon.indigo),
            'apk' => const FeatureIcon(Icons.android, color: FeatureIcon.jade),
            _ => const FeatureIcon(
              Icons.insert_drive_file,
              color: FeatureIcon.blue,
            ),
          };
    return HyperPreference(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: full ? null : glyph,
      onTap: () => _open(file),
      title: Text(
        title.replaceAll('_', '_\u200B'),
        semanticsLabel: file.name,
        style: const TextStyle(fontSize: 16),
      ),

      detail: full
          ? Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  glyph,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '$stamp\n${file.formattedSize}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          : Text(
              dated
                  ? '${stamp.substring(11)}${compact ? '\n' : ' · '}${file.formattedSize}'
                  : '${file.formattedSize} · $stamp',
              style: theme.textTheme.bodySmall,
            ),
      trailing: HyperIconAction(
        icon: const HyperIcon(Icons.share),
        onPressed: () => _shareFile(file),
        tooltip: '分享',
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}

/// Show saved files screen
Future<void> showSavedFilesScreen(
  BuildContext context, {
  String initialSubDir = '',
}) async {
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (context) => SavedFilesScreen(initialSubDir: initialSubDir),
    ),
  );
}
