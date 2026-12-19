import 'package:material_ui/material_ui.dart';

import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../widgets/common/glass_bottom_sheet.dart';

/// Exposes the standing policy on demand. Specific risks and confirmation
/// details still appear directly with the operation they apply to.
class AssistantRules extends StatelessWidget {
  const AssistantRules({
    super.key,
    required this.title,
    required this.paragraphs,
  });
  final String title;
  final List<String> paragraphs;

  @override
  Widget build(BuildContext context) => HyperIconAction(
    tooltip: title,
    icon: const HyperIcon(Icons.info_outline),
    onPressed: () => showGlassContentBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: Theme.of(sheet).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              for (final text in paragraphs)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(text, style: Theme.of(sheet).textTheme.bodyLarge),
                ),
              const SizedBox(height: 22),
              HyperAction(
                tone: HyperTone.secondary,
                onPressed: () => Navigator.pop(sheet),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
