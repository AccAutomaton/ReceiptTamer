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
    this.toolbarFilters,
  });

  final String title;
  final Widget child;
  final VoidCallback onFilter;
  final VoidCallback onSearch;
  final bool invoice;
  final bool scoped;
  final Widget? toolbarFilters;

  @override
  Widget build(BuildContext context) {
    return HyperFlow(
      title: title,
      mainTab: !scoped,
      pinContent: true,
      compactControls: toolbarFilters,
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
          HyperTool(
            symbol: MiuixIcons.os4.filter,
            tooltip: '筛选',
            persistent: true,
            onPressed: onFilter,
          ),
        ],
      ],
      content: (context, top) => Padding(
        padding: EdgeInsets.only(top: top),
        child: child,
      ),
    );
  }
}
