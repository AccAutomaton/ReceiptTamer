import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_system_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_canvas.dart';

class GlassPageScaffold extends StatelessWidget {
  const GlassPageScaffold({
    super.key,
    this.appBar,
    this.tint = const Color(0xFF7EBFF7),
    this.light = const Color(0xFF99DFCC),
    required this.body,
    this.extendBody = false,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.resizeToAvoidBottomInset,
  });

  final Color tint;
  final Color light;
  final PreferredSizeWidget? appBar;
  final Widget body;
  final bool extendBody;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    final overlayStyle = AppSystemUi.overlayStyleFor(
      Theme.of(context).brightness,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: BackdropGroup(
        child: Stack(
          fit: StackFit.expand,
          children: [
            HyperCanvas(grouped: true, tint: tint, light: light, height: 355),
            Scaffold(
              extendBody: extendBody,
              backgroundColor: Colors.transparent,
              appBar: appBar,
              body: body,
              floatingActionButton: floatingActionButton,
              bottomNavigationBar: bottomNavigationBar,
              resizeToAvoidBottomInset: resizeToAvoidBottomInset,
            ),
          ],
        ),
      ),
    );
  }
}
