import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/common/scroll_edge_fog.dart';
import 'hyper_canvas.dart';
import 'hyper_flow.dart';

/// A full-height settings list. The keyboard resizes the viewport while the
/// expanded header remains part of the scroll range, above the first control.
class PreferencePage extends StatelessWidget {
  const PreferencePage({
    super.key,
    required this.title,
    required this.children,
    this.onRefresh,
    this.tint = const Color(0xFF90B7FF),
  });
  final String title;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Color tint;

  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).height < 500;

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    final safe = MediaQuery.paddingOf(context);
    return Scaffold(
      body: HyperFlow(
        title: title,
        pinContent: compact,
        background: HyperCanvas(grouped: true, tint: tint, height: 355),
        leading: ModalRoute.of(context)?.impliesAppBarDismissal == true
            ? HyperTool(
                symbol: MiuixIcons.os4.back,
                tooltip: '返回',
                persistent: true,
                onPressed: () => Navigator.maybePop(context),
              )
            : null,
        onRefresh: onRefresh,
        content: (context, top) => Padding(
          padding: EdgeInsets.fromLTRB(
            safe.left,
            compact ? top : 0,
            safe.right,
            safe.bottom,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ScrollEdgeFog(
                showTop: false,
                showBottom: safe.bottom > 0,
                bottomHeight: 14,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    compact ? 4 : top + 8,
                    16,
                    28,
                  ),
                  children: children,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
