import 'dart:io';

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' as pdfrx;
import 'package:share_plus/share_plus.dart';

import 'package:receipt_tamer/core/services/pdfrx_font_service.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_system_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';

/// A local original. The whole surface opens the viewer. Pinch zoom is
/// independent from the fullscreen viewer's transform.
class ReceiptPreview extends StatelessWidget {
  const ReceiptPreview({
    super.key,
    required this.imagePath,
    required this.onOpen,
    this.pdf = false,
    this.height,
    this.width,
    this.interactive = true,
    this.placeholder,
  });

  final String imagePath;
  final VoidCallback onOpen;
  final bool pdf;
  final double? height;
  final double? width;
  final bool interactive;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final file = File(imagePath);
    final info = file.statSync();
    final present = info.type == FileSystemEntityType.file && info.size > 0;
    final scheme = Theme.of(context).colorScheme;
    final hint = pdf ? '查看 PDF 文档' : '查看图片';
    final Widget body;
    if (!present) {
      body =
          placeholder ??
          _PreviewMessage(
            icon: Icons.broken_image_outlined,
            text: pdf ? '文件不存在' : '图片不存在',
          );
    } else {
      final Widget original = pdf
          ? _PdfThumbnail(path: imagePath)
          : Image.file(
              file,
              fit: BoxFit.contain,
              errorBuilder: (context, error, trace) => const _PreviewMessage(
                icon: Icons.error_outline,
                text: '加载失败',
              ),
            );
      body = Semantics(
        button: true,
        label: hint,
        hint: interactive ? '轻触全屏查看，双指缩放' : '轻触全屏查看',
        child: HyperPress(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(23),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (interactive)
                _ZoomableDocument(key: ValueKey(imagePath), child: original)
              else
                original,
              Positioned(
                right: 6,
                bottom: 6,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: MiuixSurface(
                      color: Colors.black.withValues(alpha: .54),
                      cornerRadius: 20,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: pdf ? 9 : 7,
                          vertical: 7,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (pdf) ...[
                              const Text(
                                'PDF',
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            const HyperIcon(
                              Icons.open_in_full,
                              size: 15,
                              color: Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      key: ValueKey(imagePath),
      height: height ?? 200,
      width: width,
      child: MiuixCard(
        cornerRadius: 23,
        colors: MiuixCardColors(
          color: AppEntityTokens.subtleFillFor(context),
          contentColor: scheme.onSurface,
        ),
        child: body,
      ),
    );
  }
}

class ReceiptRepairAction extends StatelessWidget {
  const ReceiptRepairAction({
    super.key,
    required this.invoice,
    this.pdf = false,
    required this.onTap,
  });
  final bool invoice;
  final bool pdf;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final title = invoice ? '补充原件' : '补充截图';
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: invoice ? '发票附件缺失，$title' : '订单图片缺失，$title',
      child: HyperPress(
        borderRadius: BorderRadius.circular(23),
        onTap: onTap,
        child: ExcludeSemantics(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      pdf ? '文件不存在' : '图片不存在',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        HyperIcon(Icons.add, size: 18, color: color),
                        const SizedBox(width: 3),
                        Text(
                          title,
                          style: Theme.of(
                            context,
                          ).textTheme.bodyMedium?.copyWith(color: color),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewMessage extends StatelessWidget {
  const _PreviewMessage({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HyperIcon(icon, size: 30, color: ink.withValues(alpha: .62)),
              const SizedBox(height: 6),
              Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PdfThumbnail extends StatelessWidget {
  const _PdfThumbnail({required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    const fallback = _PreviewMessage(
      icon: Icons.picture_as_pdf_outlined,
      text: '无法预览 PDF',
    );
    return pdfrx.PdfDocumentViewBuilder(
      documentRef: ReceiptPdfRef(path),
      loadingBuilder: (_) => const Center(child: HyperProgress()),
      errorBuilder: (_, error, _) => error is pdfrx.PdfPasswordException
          ? const _PreviewMessage(icon: Icons.lock_outline, text: 'PDF 已加密')
          : fallback,
      builder: (context, document) {
        if (document == null || document.pages.isEmpty) return fallback;
        return Padding(
          padding: const EdgeInsets.all(8),
          child: pdfrx.PdfPageView(
            document: document,
            pageNumber: 1,
            maximumDpi: 125,
            backgroundColor: Colors.white,
          ),
        );
      },
    );
  }
}

/// Leave a single finger free to scroll the page until the user zooms in.
class _ZoomableDocument extends StatefulWidget {
  const _ZoomableDocument({super.key, required this.child});
  final Widget child;
  @override
  State<_ZoomableDocument> createState() => _ZoomableDocumentState();
}

class _ZoomableDocumentState extends State<_ZoomableDocument> {
  final _transform = TransformationController();
  bool _pan = false;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  // A vertical Scrollable normally wins over the viewer's scale recognizer
  // for a single finger. Claim that drag only while the image is zoomed.
  void _drag(DragUpdateDetails details) {
    final matrix = _transform.value.clone();
    final scale = matrix.getMaxScaleOnAxis();
    if (scale <= 1) return;
    final y = matrix.entry(1, 3) + details.delta.dy;
    matrix.setEntry(1, 3, y.clamp(context.size!.height * (1 - scale), 0.0));
    _transform.value = matrix;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onVerticalDragUpdate: _pan ? _drag : null,
    child: InteractiveViewer(
      transformationController: _transform,
      minScale: .5,
      maxScale: 4,
      panEnabled: _pan,
      onInteractionEnd: (_) {
        final zoomed = _transform.value.getMaxScaleOnAxis() > 1.001;
        if (zoomed != _pan) setState(() => _pan = zoomed);
      },
      child: widget.child,
    ),
  );
}

class ReceiptImageViewer extends StatefulWidget {
  final String imagePath;

  final String subject;

  const ReceiptImageViewer({
    super.key,
    required this.imagePath,
    required this.subject,
  });

  @override
  State<ReceiptImageViewer> createState() => _ReceiptImageViewerState();
}

class _ReceiptImageViewerState extends State<ReceiptImageViewer> {
  int _turns = 0;

  @override
  void didUpdateWidget(ReceiptImageViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imagePath != widget.imagePath) _turns = 0;
  }

  @override
  Widget build(BuildContext context) {
    final file = File(widget.imagePath);
    final systemUiStyle = AppSystemUi.overlayStyleFor(Brightness.dark);
    final Widget content;
    if (!file.existsSync()) {
      content = Scaffold(
        backgroundColor: Colors.black,
        appBar: HyperBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,

          systemOverlayStyle: systemUiStyle,
        ),
        body: const Center(
          child: Text('图片不存在', style: TextStyle(color: Colors.white)),
        ),
      );
    } else {
      content = Scaffold(
        backgroundColor: Colors.black,
        appBar: HyperBar(
          backgroundColor: Colors.transparent,

          foregroundColor: Colors.white,
          systemOverlayStyle: systemUiStyle,
          actions: [
            HyperIconAction(
              tooltip: '向左旋转',
              icon: const HyperIcon(Icons.rotate_left),
              onPressed: () => setState(() => _turns = (_turns + 3) % 4),
            ),
            HyperIconAction(
              tooltip: '分享',
              icon: const HyperIcon(Icons.share),
              onPressed: () async {
                try {
                  await SharePlus.instance.share(
                    ShareParams(
                      files: [XFile(widget.imagePath)],
                      subject: widget.subject,
                    ),
                  );
                } catch (_) {
                  if (context.mounted) {
                    AppNotice.error(context, '无法分享图片');
                  }
                }
              },
            ),
          ],
        ),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Navigator.of(context).maybePop();
          },
          child: SafeArea(
            top: false,
            child: Center(
              child: InteractiveViewer(
                key: ValueKey(_turns),
                minScale: 0.5,
                maxScale: 5.0,
                child: RotatedBox(
                  quarterTurns: _turns,
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Text(
                      '无法预览图片',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return AnnotatedRegion(
      key: const ValueKey('full_screen_image_system_ui'),
      value: systemUiStyle,
      child: content,
    );
  }
}
