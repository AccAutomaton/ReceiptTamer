import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';

import 'assistant_aura.dart';

class AssistantWelcome extends StatelessWidget {
  const AssistantWelcome({
    super.key,
    required this.bottomClearance,
    required this.onPick,
    required this.onPrompt,
  });

  final double bottomClearance;
  final VoidCallback onPick;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = AppPalette.isDark(context);
    final labelSize = MediaQuery.textScalerOf(context).scale(14);

    return LayoutBuilder(
      builder: (context, constraints) {
        final space = (constraints.maxHeight - bottomClearance).clamp(
          0.0,
          double.infinity,
        );
        final tight = space < 420;
        final avatar = (space * .31).clamp(100.0, 196.0);
        final vertical = constraints.maxWidth < (labelSize * 7 + 56) * 2 + 10;

        final landscape = constraints.maxWidth >= 500 && space < 300;
        Widget fit(Widget child) =>
            landscape ? FittedBox(fit: BoxFit.scaleDown, child: child) : child;
        Widget suggestion(
          String label,
          IconData icon,
          Color color,
          String prompt,
        ) => HyperAction(
          onPressed: () => onPrompt(prompt),
          tone: HyperTone.secondary,
          backgroundColor: dark
              ? const Color(0xDB24242D)
              : Colors.white.withValues(alpha: .88),
          foregroundColor: colors.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          minimumSize: const Size(48, 52),
          radius: 26,
          textStyle: theme.textTheme.bodyMedium,
          icon: HyperIcon(icon, color: color, size: 21),
          child: fit(Text(label)),
        );
        final write = suggestion(
          '写一段催票消息',
          Icons.edit_note_rounded,
          dark ? const Color(0xFFC5ADFF) : const Color(0xFF8251EB),
          '帮我给外卖商家写一段简短、礼貌的催票消息。',
        );
        final query = suggestion(
          '本月未关联订单',
          Icons.search_rounded,
          dark ? const Color(0xFF46DDC6) : const Color(0xFF008E7A),
          '本月未关联的有哪些',
        );

        final greeting = Text(
          '今天想做什么？',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w500,
            fontSize: landscape ? 20 : 27,
            letterSpacing: .1,
          ),
          textAlign: TextAlign.center,
        );
        final add = HyperAction(
          onPressed: onPick,
          radius: 32,
          minimumSize: Size(48, landscape ? 52 : 61),
          icon: const HyperIcon(Icons.note_add_outlined, size: 25),
          textStyle: theme.textTheme.titleMedium?.copyWith(
            fontSize: landscape ? 16 : 18,
          ),
          child: fit(const Text('添加订单或发票')),
        );
        return SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.only(bottom: bottomClearance),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: space),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (landscape) ...[
                  Row(
                    children: [
                      AssistantAura(height: (space - 64).clamp(25.0, 50.0)),
                      Expanded(child: fit(greeting)),
                    ],
                  ),
                  SizedBox(height: space < 110 ? 4 : 8),
                  Row(
                    children: [
                      Expanded(flex: 11, child: add),
                      const SizedBox(width: 8),
                      Expanded(flex: 10, child: write),
                      const SizedBox(width: 8),
                      Expanded(flex: 10, child: query),
                    ],
                  ),
                ] else ...[
                  SizedBox(height: tight ? 4 : 12),
                  AssistantAura(height: avatar),
                  const SizedBox(height: 12),
                  greeting,
                  SizedBox(height: tight ? 20 : 36),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        add,
                        const SizedBox(height: 12),
                        if (vertical) ...[
                          write,
                          const SizedBox(height: 10),
                          query,
                        ] else
                          Row(
                            children: [
                              Expanded(child: write),
                              const SizedBox(width: 10),
                              Expanded(child: query),
                            ],
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: tight ? 28 : 40),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
