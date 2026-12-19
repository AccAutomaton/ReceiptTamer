import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' as pdfrx;
import 'package:share_plus/share_plus.dart';

import 'package:receipt_tamer/core/services/pdfrx_font_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_preview.dart';

class InvoiceImagePreview extends StatelessWidget {
  const InvoiceImagePreview({
    super.key,
    required this.imagePath,
    this.height,
    this.width,
    this.interactive = true,
    this.onTap,
    this.placeholder,
  });

  final String imagePath;
  final double? height;
  final double? width;
  final bool interactive;
  final VoidCallback? onTap;
  final Widget? placeholder;

  bool get isPdf => imagePath.toLowerCase().endsWith('.pdf');

  @override
  Widget build(BuildContext context) => ReceiptPreview(
    imagePath: imagePath,
    height: height,
    width: width,
    interactive: interactive,
    placeholder: placeholder,
    pdf: isPdf,

    onOpen:
        onTap ??
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => isPdf
                ? FullScreenPdfPreview(filePath: imagePath)
                : FullScreenImagePreview(imagePath: imagePath),
          ),
        ),
  );
}

class FullScreenImagePreview extends ReceiptImageViewer {
  const FullScreenImagePreview({super.key, required super.imagePath})
    : super(subject: '分享图片');
}

/// Full screen PDF preview with PDFium-based rendering.
class FullScreenPdfPreview extends StatefulWidget {
  const FullScreenPdfPreview({
    super.key,
    required this.filePath,
    this.onShare,
    this.onOpen,
  });
  final String filePath;
  final VoidCallback? onShare;
  final VoidCallback? onOpen;

  @override
  State<FullScreenPdfPreview> createState() => _FullScreenPdfPreviewState();
}

class _FullScreenPdfPreviewState extends State<FullScreenPdfPreview> {
  late ReceiptPdfRef _ref = ReceiptPdfRef(widget.filePath, isolated: true);
  final _controller = pdfrx.PdfViewerController();
  List<pdfrx.PdfPage>? _original;
  int _turns = 0;
  int _current = 1;
  int _total = 0;

  @override
  void didUpdateWidget(covariant FullScreenPdfPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) {
      _ref = ReceiptPdfRef(widget.filePath, isolated: true);
      _original = null;
      _turns = 0;
      _current = 1;
      _total = 0;
    }
  }

  // 上下两页同时可见时，库默认会持续锁定仍有一半可见的上一页。
  // 用视口中线判断翻页，并保证滑到底部能显示最后一页。
  static int? _visiblePage(
    Rect viewport,
    List<Rect> pages,
    pdfrx.PdfViewerController _,
  ) {
    if (pages.isEmpty) return null;
    if (viewport.top <= pages.first.top) return 1;
    if (viewport.bottom >= pages.last.bottom) return pages.length;
    var low = 0;
    var high = pages.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final split = (pages[mid].bottom + pages[mid + 1].top) / 2;
      if (viewport.center.dy < split) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low + 1;
  }

  Future<void> _rotate() async {
    if (!_controller.isReady) return;
    final doc = _controller.document;
    final original = _original ??= List.of(doc.pages);
    final current = _current;
    final next = (_turns + 3) % 4;
    try {
      doc.pages = next == 0
          ? List.of(original)
          : [
              for (final page in original)
                page.rotatedBy(pdfrx.PdfPageRotation.values[next]),
            ];
      setState(() => _turns = next);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          _turns != next ||
          !_controller.isReady ||
          !identical(_controller.document, doc)) {
        return;
      }
      final page = _controller.layout.pageLayouts[current - 1];
      final width = _controller.viewSize.width - _controller.params.margin * 2;
      if (width <= 0 || page.width <= 0) return;
      await _controller.goTo(
        _controller.calcMatrixFor(page.center, zoom: width / page.width),
        duration: Duration.zero,
      );
    } catch (_) {
      if (mounted) AppNotice.error(context, '无法旋转预览');
    }
  }

  Future<void> _share() async {
    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(widget.filePath)], subject: '分享 PDF 文档'),
      );
    } catch (_) {
      if (mounted) AppNotice.error(context, '无法分享 PDF 文件');
    }
  }

  @override
  Widget build(BuildContext context) {
    final exists = File(widget.filePath).existsSync();
    final background = Theme.of(context).colorScheme.surface;
    return Scaffold(
      backgroundColor: background,
      appBar: HyperBar(
        title: Text(
          _total <= 1
              ? 'PDF 预览'
              : widget.onOpen != null
              ? 'PDF  $_current / $_total'
              : 'PDF 预览  $_current / $_total',
        ),
        actions: [
          if (_total > 0)
            HyperIconAction(
              tooltip: '向左旋转',
              icon: const HyperIcon(Icons.rotate_left),
              onPressed: _rotate,
            ),
          if (widget.onOpen case final open?)
            HyperIconAction(
              tooltip: '用其他应用打开',
              icon: const HyperIcon(Icons.open_in_new),
              onPressed: open,
            ),
          if (exists)
            HyperIconAction(
              tooltip: '分享',
              icon: const HyperIcon(Icons.share),
              onPressed: widget.onShare ?? _share,
            ),
        ],
      ),
      body: !exists
          ? const EmptyState(
              icon: Icons.broken_image_outlined,
              title: 'PDF 文件不存在',
              isCompact: true,
            )
          : SafeArea(
              top: false,
              child: pdfrx.PdfViewer(
                _ref,
                controller: _controller,
                fontManager: _ref.fontManager,
                params: pdfrx.PdfViewerParams(
                  backgroundColor: background,
                  margin: 10,
                  pageDropShadow: const BoxShadow(
                    color: Color(0x18000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                  annotationRenderingMode:
                      pdfrx.PdfAnnotationRenderingMode.annotationAndForms,
                  calculateCurrentPageNumber: _visiblePage,
                  onViewerReady: (document, controller) {
                    if (mounted && document.pages.length != _total) {
                      setState(() {
                        _total = document.pages.length;
                        _current = controller.pageNumber ?? 1;
                      });
                    }
                  },
                  onPageChanged: (page) {
                    if (mounted && page != null && page != _current) {
                      setState(() => _current = page);
                    }
                  },
                  loadingBannerBuilder: (_, _, _) =>
                      const Center(child: HyperProgress()),
                  errorBannerBuilder: (_, error, _, _) =>
                      error is pdfrx.PdfPasswordException
                      ? const EmptyState(
                          icon: Icons.lock_outline,
                          title: 'PDF 已加密',
                          isCompact: true,
                        )
                      : const EmptyState(
                          icon: Icons.picture_as_pdf_outlined,
                          title: '无法预览 PDF',
                          isCompact: true,
                        ),
                ),
              ),
            ),
    );
  }
}
