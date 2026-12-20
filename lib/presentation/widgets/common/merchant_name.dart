import 'package:material_ui/material_ui.dart';

/// Keeps a short last line from stranding one or two characters of a shop or
/// seller name. Only the available width changes, never the source text.
class MerchantName extends StatelessWidget {
  const MerchantName(this.name, {super.key, this.style, this.maxLines});

  final String name;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      name,
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    );
    if (name.length < 5 || name.contains('\n') || maxLines == 1) return label;

    return LayoutBuilder(
      builder: (context, constraints) {
        final effective = DefaultTextStyle.of(context).style.merge(style);
        final scaler = MediaQuery.textScalerOf(context);
        final em = scaler.scale(effective.fontSize ?? 14);
        final width = constraints.maxWidth;
        // Single-line names and very narrow columns need no extra layout.
        final advance = em + (effective.letterSpacing ?? 0);
        if (width < 5 * em || name.length * advance <= width) return label;

        final painter = TextPainter(
          text: TextSpan(text: name, style: effective),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
          maxLines: maxLines ?? 4,
        );
        try {
          painter.layout(maxWidth: width);
          final lines = painter.computeLineMetrics();
          if (painter.didExceedMaxLines ||
              lines.length < 2 ||
              lines.last.width > 2.5 * em) {
            return label;
          }

          final total = lines.fold(0.0, (sum, line) => sum + line.width);
          // Allow for a whole glyph at the break, including letter spacing.
          final target = (total / lines.length + em).ceilToDouble();
          if (target >= width) return label;

          // Punctuation and mixed scripts can force an earlier break.
          painter.layout(maxWidth: target);
          final wrapped = painter.computeLineMetrics();
          if (painter.didExceedMaxLines ||
              wrapped.length != lines.length ||
              wrapped.last.width <= lines.last.width) {
            return label;
          }
          return Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: SizedBox(width: target, child: label),
          );
        } finally {
          painter.dispose();
        }
      },
    );
  }
}
