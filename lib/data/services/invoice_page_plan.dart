import 'package:pdfrx/pdfrx.dart' as pdfrx;

import '../models/invoice.dart';
import 'ledger_coordinator.dart';

typedef MultiPageInvoice = ({Invoice invoice, int pages});

enum InvoicePageMode { all, first }

/// A decision belongs to this export only. Retrying the same export must not
/// include new pages that were absent at confirmation time.
class InvoicePagePlan {
  const InvoicePagePlan.single()
    : _counts = const {},
      mode = InvoicePageMode.first;

  InvoicePagePlan.selected(List<MultiPageInvoice> sources, this.mode)
    : _counts = Map.unmodifiable({
        for (final source in sources)
          source.invoice.imagePath.trim(): source.pages,
      });

  final Map<String, int> _counts;
  final InvoicePageMode mode;

  int pagesToRender(Invoice invoice, int pages) {
    if (pages <= 0) throw const FormatException('发票 PDF 没有页面');
    final expected = _counts[invoice.imagePath.trim()] ?? 1;
    if (pages != expected) throw const LedgerChanged();
    return mode == InvoicePageMode.all ? pages : 1;
  }

  static Future<List<MultiPageInvoice>> inspect(
    Iterable<Invoice> invoices,
  ) async {
    final sources = <MultiPageInvoice>[];
    for (final invoice in invoices) {
      final path = invoice.imagePath.trim();
      if (!path.toLowerCase().endsWith('.pdf')) continue;
      try {
        await pdfrx.pdfrxFlutterInitialize();
        final doc = await pdfrx.PdfDocument.openFile(path);
        try {
          final pages = doc.pages.length;
          if (pages > 1) sources.add((invoice: invoice, pages: pages));
        } finally {
          await doc.dispose();
        }
      } catch (_) {
        // Missing or unreadable files keep the normal per-material repair
        // flow. A file that becomes readable is checked again at rendering.
      }
    }
    return List.unmodifiable(sources);
  }
}
