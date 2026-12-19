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
class FullScreenPdfPreview extends StatelessWidget {
  final String filePath;

  final VoidCallback? onShare;

  const FullScreenPdfPreview({super.key, required this.filePath, this.onShare});

  @override
  Widget build(BuildContext context) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        appBar: HyperBar(title: const Text('PDF 预览')),
        body: const Center(child: Text('PDF文件不存在')),
      );
    }

    return Scaffold(
      appBar: HyperBar(
        title: const Text('PDF 预览'),
        actions: [
          HyperIconAction(
            tooltip: '分享',
            icon: const HyperIcon(Icons.share),
            onPressed:
                onShare ??
                () async {
                  try {
                    await SharePlus.instance.share(
                      ShareParams(files: [XFile(filePath)], subject: '分享PDF文档'),
                    );
                  } catch (e) {
                    if (context.mounted) {
                      AppNotice.error(context, '分享失败: $e');
                    }
                  }
                },
          ),
        ],
      ),
      body: _PdfrxInvoicePdfViewer(file: file),
    );
  }
}

class _PdfrxInvoicePdfViewer extends StatefulWidget {
  const _PdfrxInvoicePdfViewer({required this.file});

  final File file;

  @override
  State<_PdfrxInvoicePdfViewer> createState() => _PdfrxInvoicePdfViewerState();
}

class _PdfrxInvoicePdfViewerState extends State<_PdfrxInvoicePdfViewer> {
  late Future<pdfrx.PdfFontManager> _fontManagerFuture;

  @override
  void initState() {
    super.initState();
    _fontManagerFuture = _createFontManager();
  }

  @override
  void didUpdateWidget(covariant _PdfrxInvoicePdfViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _fontManagerFuture = _createFontManager();
    }
  }

  Future<pdfrx.PdfFontManager> _createFontManager() async {
    final pdfBytes = await widget.file.readAsBytes();
    return PdfrxFontService.instance.createPreparedFontManagerForPdfBytes(
      pdfBytes,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<pdfrx.PdfFontManager>(
      future: _fontManagerFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('PDF加载失败: ${snapshot.error}'));
        }

        if (!snapshot.hasData) {
          return const Center(child: HyperProgress());
        }

        return pdfrx.PdfViewer.file(
          widget.file.path,
          fontManager: snapshot.data,
          params: const pdfrx.PdfViewerParams(
            annotationRenderingMode:
                pdfrx.PdfAnnotationRenderingMode.annotationAndForms,
          ),
        );
      },
    );
  }
}
