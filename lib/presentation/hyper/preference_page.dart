import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: HyperFlow(
        title: title,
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
        content: (context, top) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                16,
                top + 8,
                16,
                MediaQuery.viewPaddingOf(context).bottom + 28,
              ),
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}
