import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_canvas.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

/// Use the same calm blue / apricot backgrounds as the two ledger tabs.
class ReceiptPage extends StatelessWidget {
  const ReceiptPage({
    super.key,
    required this.invoice,
    required this.bar,
    required this.children,
    this.footer,
    this.controller,
  });

  final bool invoice;
  final HyperBar bar;
  final List<Widget> children;
  final Widget? footer;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        invoice
            ? const HyperCanvas(
                grouped: true,
                tint: Color(0xFFFFAA87),
                light: Color(0xFFFFD9A4),
              )
            : const HyperCanvas(grouped: true),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: bar,
          bottomNavigationBar: footer,
          body: SafeArea(
            top: false,
            bottom: footer == null,
            child: ScrollEdgeFog(
              showBottom: false,
              topHeight: 14,
              fadeTopToTransparent: true,
              child: SingleChildScrollView(
                controller: controller,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class ReceiptAmountHeader extends StatelessWidget {
  const ReceiptAmountHeader({
    super.key,
    required this.label,
    required this.amount,
    required this.mark,
    required this.preview,
  });
  final String label;
  final String amount;
  final LedgerMark mark;
  final Widget preview;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final stacked =
          box.maxWidth < 294 || MediaQuery.textScalerOf(context).scale(16) > 24;
      final amountView = Padding(
        padding: const EdgeInsetsDirectional.only(start: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                LedgerGlyph(mark, diameter: 36),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                amount,
                style: AppTypography.amount(context, fontSize: 42),
              ),
            ),
          ],
        ),
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            amountView,
            const SizedBox(height: 16),
            SizedBox(height: 188, child: preview),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: amountView),
          const SizedBox(width: 12),
          SizedBox(
            width: (box.maxWidth * .39).clamp(112, 204),
            height: 146,
            child: preview,
          ),
        ],
      );
    },
  );
}

class ReceiptGroup extends StatelessWidget {
  const ReceiptGroup({
    super.key,
    required this.title,
    this.action,
    required this.children,
    this.dividerInset = 18,
  });
  final String title;
  final Widget? action;
  final List<Widget> children;
  final double dividerInset;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 16, 4, 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ?action,
            ],
          ),
        ),
        AppCard(
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.symmetric(vertical: 5),
          borderRadius: BorderRadius.circular(26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, child) in children.indexed) ...[
                if (i > 0)
                  HyperDivider(height: 1, indent: dividerInset, endIndent: 18),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class ReceiptFact extends StatelessWidget {
  const ReceiptFact(this.label, this.value, {super.key, this.copyable = false});
  factory ReceiptFact.recorded(String value) {
    final date = DateTime.tryParse(value);
    return ReceiptFact(
      '录入时间',
      date == null
          ? value
          : DateFormatter.formatDisplayWithTime(date.toLocal()),
    );
  }
  final String label;
  final String value;
  final bool copyable;

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) AppNotice.success(context, '已复制$label');
    } on PlatformException {
      if (context.mounted) AppNotice.error(context, '复制失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canCopy = copyable && value.trim().isNotEmpty;
    final caption = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final copy = HyperIconAction(
      tooltip: '复制$label',
      foregroundColor: theme.colorScheme.primary,
      iconSize: 18,
      icon: const HyperIcon(Icons.copy_outlined),
      onPressed: () => _copy(context),
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(18, 0, canCopy ? 5 : 18, 0),
      child: LayoutBuilder(
        builder: (context, box) {
          final text = Text(
            value.trim().isEmpty ? '-' : value,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          );
          final measure = TextPainter(
            text: TextSpan(
              children: [
                TextSpan(text: label, style: caption.style),
                TextSpan(text: text.data, style: text.style),
              ],
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final stacked =
              measure.width.ceil() + 16 + (canCopy ? 48 : 0) > box.maxWidth ||
              value.contains('\n');
          measure.dispose();
          if (stacked) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: canCopy ? 3 : 10),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [caption, const SizedBox(height: 4), text],
                      ),
                    ),
                  ),
                  if (canCopy) copy,
                ],
              ),
            );
          }
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(
              children: [
                caption,
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: text,
                    ),
                  ),
                ),
                if (canCopy) copy,
              ],
            ),
          );
        },
      ),
    );
  }
}

class RelatedReceipt extends StatelessWidget {
  const RelatedReceipt({
    super.key,
    required this.mark,
    required this.title,
    required this.amount,
    required this.metadata,
    required this.onTap,
  });
  final LedgerMark mark;
  final String title;
  final String metadata;
  final String amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return HyperPreference(
      onTap: onTap,
      leading: LedgerGlyph(mark),
      trailing: onTap == null ? null : const HyperIcon(Icons.chevron_right),
      title: LayoutBuilder(
        builder: (context, box) {
          final amountText = FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              style: AppTypography.amount(context, fontSize: 18),
            ),
          );
          if (MediaQuery.textScalerOf(context).scale(16) * 11 > box.maxWidth) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(title), const SizedBox(height: 4), amountText],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(title)),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .44),
                child: amountText,
              ),
            ],
          );
        },
      ),
      detail: metadata.isEmpty ? null : Text(metadata),
    );
  }
}
