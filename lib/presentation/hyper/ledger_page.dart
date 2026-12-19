import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'hyper_canvas.dart';
import 'hyper_flow.dart';

/// Orders and invoices share one collapsible bar, separate filters and
/// repositories. The month rail stays in the viewport below the pinned filter.
class LedgerPage extends StatelessWidget {
  const LedgerPage({
    super.key,
    required this.title,
    required this.child,
    required this.onFilter,
    required this.onSearch,
    this.invoice = false,
    this.scoped = false,
  });

  final String title;
  final Widget child;
  final VoidCallback onFilter;
  final VoidCallback onSearch;
  final bool invoice;
  final bool scoped;

  @override
  Widget build(BuildContext context) {
    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final narrow = !scoped && width < 350;
    return HyperFlow(
      title: title,
      pinContent: true,
      smallTitleLimit: narrow ? ((width - 244) / 4).clamp(17.0, 24.0) : 24,
      background: HyperCanvas(
        tint: invoice ? const Color(0xFFFFB881) : const Color(0xFF91C0FF),
        light: invoice ? const Color(0xFFFFE1A2) : const Color(0xFFA0EBE5),
        height: 330,
        grouped: true,
      ),
      leading: scoped && Navigator.canPop(context)
          ? HyperTool(
              symbol: MiuixIcons.os4.back,
              tooltip: '返回',
              onPressed: () => Navigator.maybePop(context),
            )
          : null,
      actions: [
        if (!scoped) ...[
          HyperTool(
            symbol: MiuixIcons.os4.search,
            tooltip: '搜索',
            persistent: true,
            onPressed: onSearch,
          ),
          SizedBox(width: narrow ? 4 : 8),
          HyperTool(
            symbol: MiuixIcons.os4.filter,
            tooltip: '筛选',
            persistent: true,
            onPressed: onFilter,
          ),
          if (!narrow) const SizedBox(width: 6),
        ],
      ],
      content: (context, top) => Padding(
        padding: EdgeInsets.only(top: top),
        child: child,
      ),
    );
  }
}
