import 'dart:io';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;

import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/utils/share_import_actions.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';

class ShareTargetScreen extends StatefulWidget {
  final List<SharedMediaItem> sharedItems;
  final List<SharedMediaItem>? incoming;
  const ShareTargetScreen({
    super.key,
    required this.sharedItems,
    this.incoming,
  });
  static const selectionBarKey = ValueKey<String>('share-target-selection-bar');

  @override
  State<ShareTargetScreen> createState() => _ShareTargetScreenState();
}

class _ShareTargetScreenState extends State<ShareTargetScreen> {
  final _inbox = ShareHandlerService();
  late bool _always = _inbox.preferAssistant.value;
  late final _batch = widget.incoming?.toSet()?..retainAll(widget.sharedItems);
  late final _selected = (_batch ?? widget.sharedItems).toSet();
  late List<SharedMediaItem> sharedItems = _orderedItems();
  bool _busy = false;

  // Shares opened from Android start with just this batch checked. Opening
  // the inbox from Home keeps the full queue in its original order.
  List<SharedMediaItem> _orderedItems() {
    final batch = _batch;
    if (batch == null) return widget.sharedItems;
    return [
      ...batch,
      for (final item in widget.sharedItems)
        if (!batch.contains(item)) item,
    ];
  }

  @override
  void didUpdateWidget(ShareTargetScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final all = _selected.length == oldWidget.sharedItems.length;
    final batch = _batch;
    if (batch != null) {
      // Additional shares stay above deferred items. Preserve a custom
      // selection and never expand the scope of an action in progress.
      final wholeBatch =
          batch.length == _selected.length && batch.containsAll(_selected);
      final pending = widget.sharedItems.toSet();
      batch
        ..retainAll(pending)
        ..addAll(pending.difference(oldWidget.sharedItems.toSet()));
      if (wholeBatch && !_busy) _selected.addAll(batch);
    }
    sharedItems = _orderedItems();
    _selected.retainAll(sharedItems);
    if (all && !_busy) _selected.addAll(sharedItems);
    if (sharedItems.length == 1) _selected.add(sharedItems.first);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toAssistant(List<SharedMediaItem> items) async {
    if (_always != _inbox.preferAssistant.value &&
        !await _inbox.setPreferAssistant(_always) &&
        mounted) {
      AppNotice.warning(context, '未能保存默认方式，本次仍通过助手录入');
    }
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
    final pending = _inbox.pendingSharedMedia?.toSet() ?? const {};
    final selected = items.where(pending.contains).toList();
    if (selected.isEmpty) return;
    _inbox.assistantShares.add(selected);
    context.go('/assistant');
  }

  @override
  Widget build(BuildContext context) {
    final all = _selected.length == sharedItems.length;
    return GlassPageScaffold(
      appBar: const HyperBar(title: Text('导入分享内容')),
      body: SafeArea(
        bottom: false,
        child: sharedItems.isEmpty
            ? EmptyState(
                icon: Icons.insert_drive_file_outlined,
                title: '没有可分享的文件',
                actionIcon: Icons.home_outlined,
                actionLabel: '返回首页',
                onAction: () => context.go('/'),
              )
            : LayoutBuilder(
                builder: (context, bounds) {
                  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                  final inline =
                      bounds.maxHeight < 435 ||
                      bounds.maxWidth < 345 ||
                      scale > 1.25;
                  final actions = _buildActions();
                  return FloatingOverlayLayout(
                    bottom: inline ? null : actions,
                    bodyBuilder: (context, padding) => CustomScrollView(
                      slivers: [
                        if (sharedItems.length > 1)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '已选 ${_selected.length} / ${sharedItems.length}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                  ),
                                  HyperAction(
                                    tone: HyperTone.text,
                                    onPressed: _busy
                                        ? null
                                        : () => setState(() {
                                            _selected.clear();
                                            if (!all) {
                                              _selected.addAll(sharedItems);
                                            }
                                          }),
                                    child: Text(all ? '取消全选' : '全选'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            inline ? 0 : padding.bottom,
                          ),
                          sliver: SliverList.builder(
                            itemCount: sharedItems.length,
                            itemBuilder: (_, index) {
                              final item = sharedItems[index];
                              return _FilePreviewCard(
                                item: item,
                                selected: sharedItems.length > 1
                                    ? _selected.contains(item)
                                    : null,
                                onChanged: _busy
                                    ? null
                                    : (_) => setState(() {
                                        if (!_selected.remove(item)) {
                                          _selected.add(item);
                                        }
                                      }),
                              );
                            },
                          ),
                        ),
                        if (inline)
                          SliverToBoxAdapter(
                            child: AppCard(
                              margin: EdgeInsets.fromLTRB(
                                16,
                                6,
                                16,
                                MediaQuery.paddingOf(context).bottom + 16,
                              ),
                              child: actions,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _buildActions() {
    final items = sharedItems.where(_selected.contains).toList();
    final images = items.where((item) => item.isImage).toList();
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final all = items.length == sharedItems.length;
    final width = MediaQuery.sizeOf(context).width / scale;
    final compact = width < 275;
    final canSubmit = !_busy && items.isNotEmpty;
    final sideBySide = images.isNotEmpty && width >= 350 && items.length < 100;
    final short = sideBySide && width < 560;
    final orders = AppButton(
      text: short
          ? '订单 · ${images.length} 张'
          : compact
          ? '添加订单 · ${images.length} 张'
          : '添加为订单 (${images.length} 张图片)',
      type: AppButtonType.secondary,
      isDense: sideBySide,
      onPressed: _busy
          ? null
          : () =>
                _run(() => importSharedItems(context, images, invoice: false)),
      icon: compact ? null : const HyperIcon(Icons.receipt_long, size: 19),
    );
    final invoices = AppButton(
      text: items.isEmpty
          ? '请选择文件'
          : short
          ? '发票 · ${items.length} 个'
          : compact
          ? '添加发票 · ${items.length} 个'
          : '添加为发票 (${items.length} 个)',
      type: AppButtonType.secondary,
      isDense: sideBySide,
      onPressed: !canSubmit
          ? null
          : () => _run(() => importSharedItems(context, items, invoice: true)),
      icon: items.isEmpty || compact
          ? null
          : const HyperIcon(Icons.description, size: 19),
    );
    return Column(
      key: ShareTargetScreen.selectionBarKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HyperToggleRow.check(
          title: Text(
            '以后都通过助手录入',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          value: _always,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          onChanged: _busy ? null : (value) => setState(() => _always = value),
        ),
        const SizedBox(height: 4),
        AppButton(
          text: '通过助手录入',
          icon: compact
              ? null
              : const HyperIcon(Icons.auto_awesome_rounded, size: 21),
          onPressed: canSubmit ? () => _run(() => _toAssistant(items)) : null,
        ),
        const SizedBox(height: 8),
        if (sideBySide)
          Row(
            children: [
              Expanded(child: orders),
              const SizedBox(width: 8),
              Expanded(child: invoices),
            ],
          )
        else ...[
          if (images.isNotEmpty) ...[orders, const SizedBox(height: 8)],
          invoices,
        ],
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (_, bounds) {
            final abandon = HyperAction(
              tone: HyperTone.text,
              foregroundColor: Theme.of(context).colorScheme.error,
              onPressed: _busy || items.isEmpty
                  ? null
                  : () => _run(() => discardSharedItems(context, items)),
              child: Text(all ? '放弃全部' : '放弃所选'),
            );
            final later = HyperAction(
              tone: HyperTone.text,
              onPressed: _busy ? null : () => leaveShareQueue(context),
              child: const Text('稍后处理'),
            );
            if (bounds.maxWidth < scale * 170 + 64) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [later, abandon],
              );
            }
            return Row(
              children: [
                Expanded(child: abandon),
                Expanded(child: later),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _FilePreviewCard extends StatelessWidget {
  const _FilePreviewCard({
    required this.item,
    required this.selected,
    required this.onChanged,
  });

  final SharedMediaItem item;
  final bool? selected;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final preview = item.isImage || item.isPdf;
    final fileName = path.posix.basename(item.path.replaceAll('\\\\', '/'));
    final narrow =
        MediaQuery.sizeOf(context).width < 360 &&
        MediaQuery.textScalerOf(context).scale(16) > 20;
    final open = !preview
        ? null
        : () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => item.isPdf
                  ? FullScreenPdfPreview(filePath: item.path)
                  : FullScreenImagePreview(imagePath: item.path),
            ),
          );
    return AppCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              label: '预览 $fileName',
              button: preview,
              container: true,
              excludeSemantics: true,
              onTap: open,
              child: HyperPress(
                onTap: open,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    narrow ? 10 : 14,
                    10,
                    selected == null ? 14 : 4,
                    10,
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: SizedBox.square(
                          dimension: narrow ? 40 : 56,
                          child: ColoredBox(
                            color: colors.surfaceContainerHighest,
                            child: item.isImage
                                ? Image.file(
                                    File(item.path),
                                    fit: BoxFit.cover,
                                    cacheWidth:
                                        (112 *
                                                MediaQuery.devicePixelRatioOf(
                                                  context,
                                                ))
                                            .round(),
                                    errorBuilder: (_, _, _) => const HyperIcon(
                                      Icons.broken_image_outlined,
                                    ),
                                  )
                                : Center(
                                    child: item.isPdf
                                        ? const DocumentGlyph(
                                            color: Color(0xFFEF5552),
                                          )
                                        : const HyperIcon(
                                            Icons.insert_drive_file_outlined,
                                          ),
                                  ),
                          ),
                        ),
                      ),
                      SizedBox(width: narrow ? 8 : 14),
                      Expanded(
                        child: Text(
                          fileName,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      if (selected == null && preview) ...[
                        const SizedBox(width: 8),
                        HyperIcon(
                          Icons.chevron_right_rounded,
                          color: colors.onSurfaceVariant,
                          size: 20,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Semantics(
                label: '选择 $fileName',
                container: true,
                excludeSemantics: true,
                checked: selected,
                onTap: onChanged == null ? null : () => onChanged!(!selected!),
                child: HyperCheck(value: selected!, onChanged: onChanged),
              ),
            ),
        ],
      ),
    );
  }
}
