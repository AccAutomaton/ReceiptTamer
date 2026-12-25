import 'package:path/path.dart' as p;

import '../../core/constants/app_constants.dart';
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
  const AssistantAttachment(this.path, {this.expectedHash})
    : _invoice = null,
      _fields = null,
      _originalName = null;

  AssistantAttachment._recorded(
    this.path,
    this._originalName,
    this.expectedHash,
  ) : _invoice = null,
      _fields = null;

  /// Preserve the user's filename even if a receipt has to supply the bytes.
  /// Field approvals do not carry over to a new attempt.
  AssistantAttachment recorded(String hash, {String? copyPath}) =>
      AssistantAttachment._recorded(copyPath ?? path, name, hash);

  AssistantAttachment.reviewed(IntakeDraft draft)
    : path = draft.path,
      _originalName = null,
      expectedHash = draft.hash.isEmpty ? null : draft.hash,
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

  static const extensions = [...AppConstants.receiptImageExtensions, 'pdf'];

  // Android assigns .img when a decoder recognizes a less common image.
  // Keep it out of the system document picker's extension list.
  static const storedExtensions = [...extensions, 'img'];

  final String path;

  final String? _originalName;
  final String? expectedHash;
  String get name => _originalName ?? p.basename(path);
  bool get isPdf => p.extension(path).toLowerCase() == '.pdf';
  bool get supported => storedExtensions.contains(
    p.extension(path).toLowerCase().replaceFirst('.', ''),
  );
}
