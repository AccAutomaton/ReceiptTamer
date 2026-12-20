import 'package:path/path.dart' as p;

import '../../core/utils/date_formatter.dart';
import 'intake.dart';

/// Only the editable form values. OCR evidence and match candidates stay
/// in the review task.
typedef ReceiptPrefill = ({
  String name,
  String number,
  String amount,
  DateTime? date,
  MealTime? meal,
  bool needsReview,
});

/// A local picker result. Pass this object only as route extra, never as
/// a URL parameter, a system share, or part of the chat payload.
class AssistantAttachment {
  const AssistantAttachment(this.path) : _invoice = null, _fields = null;

  AssistantAttachment.reviewed(IntakeDraft draft)
    : path = draft.path,
      _invoice = draft.isInvoice,
      _fields = draft.multiple || draft.hash.isEmpty
          ? null
          : (
              name: draft.name,
              number: draft.number,
              amount: draft.amountCents == null
                  ? ''
                  : (draft.amountCents! / 100).toStringAsFixed(2),
              date: draft.date,
              meal: draft.isInvoice ? null : draft.mealType,
              needsReview:
                  draft.requiresReview && draft.originalReadable != false,
            );

  final bool? _invoice;
  final ReceiptPrefill? _fields;

  // A payment and a face value are not interchangeable.
  ReceiptPrefill? fieldsFor({required bool invoice}) =>
      invoice == _invoice ? _fields : null;

  static const extensions = ['jpg', 'jpeg', 'png', 'webp', 'pdf'];

  final String path;

  String get name => p.basename(path);
  bool get isPdf => p.extension(path).toLowerCase() == '.pdf';
  bool get supported =>
      extensions.any((ext) => p.extension(path).toLowerCase() == '.$ext');
}
