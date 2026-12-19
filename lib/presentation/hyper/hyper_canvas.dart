import 'package:material_ui/material_ui.dart';

/// A continuous page, with the app's section colour diffused into the top
/// behind the system bars. The lower canvas matches the scrolling ledger.
class HyperCanvas extends StatelessWidget {
  const HyperCanvas({
    super.key,
    this.tint = const Color(0xFF55ACFF),
    this.light = const Color(0xFF87E5EF),
    this.height = 440,
    this.grouped = false,
  });

  final Color tint;
  final Color light;
  final double height;
  final bool grouped;

  static Color paper(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF101012)
      : const Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = grouped
        ? Theme.of(context).scaffoldBackgroundColor
        : paper(context);
    if (MediaQuery.highContrastOf(context)) return ColoredBox(color: bg);
    return ColoredBox(
      color: bg,
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: height + MediaQuery.paddingOf(context).top,
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(.76, -.78),
                radius: .93,
                colors: [
                  tint.withValues(alpha: dark ? .28 : .32),
                  tint.withValues(alpha: 0),
                ],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-1.1, -.28),
                  radius: .64,
                  colors: [
                    light.withValues(alpha: dark ? .19 : .31),
                    light.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
