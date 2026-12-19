import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

/// Shared by order and invoice details. Each page supplies its own labelled amount.
class ReceiptAmountHeader extends StatelessWidget {
  const ReceiptAmountHeader({
    super.key,
    required this.label,
    required this.amount,
  });

  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                amount,
                style: AppTypography.amount(context, fontSize: 34),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
