import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/services/invoice_page_plan.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/merchant_name.dart';

/// Do not hold a ledger lock while the user is deciding. Both callers check
/// the captured revision again before generating any material.
Future<InvoicePagePlan?> chooseInvoicePages(
  BuildContext context,
  Iterable<Invoice> invoices, {
  required int revision,
}) async {
  final sources = await InvoicePagePlan.inspect(invoices);
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) {
    return null;
  }
  if (revision != LedgerCoordinator.revision) throw const LedgerChanged();
  if (sources.isEmpty) return const InvoicePagePlan.single();

  final mode = await showDialog<InvoicePageMode>(
    context: context,
    builder: (_) => InvoicePageDialog(sources: sources),
  );
  return mode == null ? null : InvoicePagePlan.selected(sources, mode);
}

class InvoicePageDialog extends StatelessWidget {
  const InvoicePageDialog({super.key, required this.sources});
  final List<MultiPageInvoice> sources;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final split = media.size.height < 440 && media.size.width >= 440;
    final heading = '${sources.length} 张发票有多页';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, source) in sources.indexed) ...[
          if (index > 0) const HyperDivider(height: 24),
          MerchantName(
            source.invoice.sellerName.trim().isEmpty
                ? '未命名销售方'
                : source.invoice.sellerName.trim(),
            style: split
                ? theme.textTheme.bodyMedium?.copyWith(height: 1.25)
                : theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            children: [
              Text(
                '${source.pages} 页',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              Text(DateFormatter.formatAmount(source.invoice.totalAmount)),
            ],
          ),
          if (source.invoice.invoiceNumber.trim().isNotEmpty)
            _number(
              source.invoice.invoiceNumber.trim(),
              theme.textTheme.bodySmall,
            ),
        ],
      ],
    );
    Widget action(String label, InvoicePageMode? mode, HyperTone tone) =>
        HyperAction(
          onPressed: () => Navigator.pop(context, mode),
          tone: tone,
          padding: split
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
              : null,
          semanticLabel: label,
          child: split
              ? FittedBox(fit: BoxFit.scaleDown, child: Text(label))
              : Text(label),
        );
    final actions = [
      action('导出全部页面', InvoicePageMode.all, HyperTone.primary),
      action('每张仅导出首页', InvoicePageMode.first, HyperTone.secondary),
      action('取消', null, HyperTone.text),
    ];

    if (!split) {
      return GlassAlertDialog(
        title: Text(heading),
        scrollable: true,
        content: details,
        actions: actions,
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) => GlassAlertDialog(
        maxWidth: 660,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 10,
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (bounds.maxHeight - 32).clamp(0.0, 300.0),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 7,
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            heading,
                            style: theme.textTheme.titleMedium?.copyWith(
                              height: 1.22,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      details,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                flex: 5,
                child: HyperDialogActions(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: actions,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _number(String number, TextStyle? style) {
    final label = Text(number, style: style);
    if (number.length > 24) return label;
    return FittedBox(
      alignment: AlignmentDirectional.centerStart,
      fit: BoxFit.scaleDown,
      child: label,
    );
  }
}
