import 'package:path/path.dart' as p;
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';

/// Batch indices are zero-based. A ledger id is always scoped by [isInvoice].
class IntakeDuplicate {
  const IntakeDuplicate({
    required this.rule,
    required this.reason,
    required this.isInvoice,
    this.ledgerId,
    this.batchIndex,
  });

  final DuplicateRule rule;
  final String reason;
  final bool isInvoice;
  final int? ledgerId;
  final int? batchIndex;

  Map<String, dynamic> toJson() => {
    'rule': rule.name,
    'reason': reason,
    'isInvoice': isInvoice,
    'ledgerId': ledgerId,
    'batchIndex': batchIndex,
  };

  factory IntakeDuplicate.fromJson(Map<String, dynamic> json) =>
      IntakeDuplicate(
        rule: DuplicateRule.values.byName(json['rule'] as String),
        reason: json['reason'] as String,
        isInvoice: json['isInvoice'] as bool,
        ledgerId: json['ledgerId'] as int?,
        batchIndex: json['batchIndex'] as int?,
      );
}

const _unchanged = Object();

/// Local preview only. [evidence] may contain personal information and must
/// never be included in a chat message, a log or a business backup.
class IntakeDraft {
  const IntakeDraft({
    required this.path,
    required this.isInvoice,
    this.amountCents,
    this.deliveryCents,
    this.billableCents,
    this.name = '',
    this.date,
    this.number = '',
    this.mealType,
    this.hash = '',
    this.evidence = '',
    this.source = '本机识别',
    this.sources = const {},
    this.warnings = const [],
    this.duplicates = const [],
    this.originalReadable,
    this.requiresReview = false,
    this.multiple = false,
    this.checked = false,
    this.error,
  });

  final String path;
  final bool isInvoice;
  final int? amountCents;
  final int? deliveryCents;
  final int? billableCents;
  final String name;
  final DateTime? date;
  final String number;
  final MealTime? mealType;
  final String hash;
  final String evidence;
  final String source;
  final Map<String, String> sources;
  final List<String> warnings;
  final List<IntakeDuplicate> duplicates;

  /// Null for older drafts or when extracted evidence already proves readability.
  final bool? originalReadable;
  final bool requiresReview;
  final bool multiple;
  final bool checked;
  final String? error;

  bool get isPdf => p.extension(path).toLowerCase() == '.pdf';
  bool get canCorrect =>
      !multiple && originalReadable != false && hash.isNotEmpty;
  bool get hasDuplicate => duplicates.isNotEmpty;

  List<String> get missing => [
    if (path.isEmpty || hash.isEmpty) '有效附件',
    if (!isInvoice && isPdf) '订单图片',
    if ((amountCents ?? 0) <= 0) isInvoice ? '价税合计' : '实付金额',
    if (date == null) isInvoice ? '开票日期' : '订单日期',
    if (!isInvoice && mealType == null) '用餐时段',
  ];

  bool get canSave =>
      checked &&
      error == null &&
      !hasDuplicate &&
      !requiresReview &&
      canCorrect &&
      missing.isEmpty;

  IntakeDraft copyWith({
    String? path,
    bool? isInvoice,
    Object? amountCents = _unchanged,
    Object? deliveryCents = _unchanged,
    Object? billableCents = _unchanged,
    String? name,
    Object? date = _unchanged,
    String? number,
    Object? mealType = _unchanged,
    String? hash,
    String? evidence,
    String? source,
    Map<String, String>? sources,
    List<String>? warnings,
    List<IntakeDuplicate>? duplicates,
    bool? originalReadable,
    bool? requiresReview,
    bool? multiple,
    bool? checked,
    Object? error = _unchanged,
  }) => IntakeDraft(
    path: path ?? this.path,
    isInvoice: isInvoice ?? this.isInvoice,
    amountCents: amountCents == _unchanged
        ? this.amountCents
        : amountCents as int?,
    deliveryCents: deliveryCents == _unchanged
        ? this.deliveryCents
        : deliveryCents as int?,
    billableCents: billableCents == _unchanged
        ? this.billableCents
        : billableCents as int?,
    name: name ?? this.name,
    date: date == _unchanged ? this.date : date as DateTime?,
    number: number ?? this.number,
    mealType: mealType == _unchanged ? this.mealType : mealType as MealTime?,
    hash: hash ?? this.hash,
    evidence: evidence ?? this.evidence,
    source: source ?? this.source,
    sources: sources ?? this.sources,
    warnings: warnings ?? this.warnings,
    duplicates: duplicates ?? this.duplicates,
    originalReadable: originalReadable ?? this.originalReadable,
    requiresReview: requiresReview ?? this.requiresReview,
    multiple: multiple ?? this.multiple,
    checked: checked ?? this.checked,
    error: error == _unchanged ? this.error : error as String?,
  );

  Map<String, dynamic> toJson() => {
    'path': path,
    'isInvoice': isInvoice,
    'amountCents': amountCents,
    'deliveryCents': deliveryCents,
    'billableCents': billableCents,
    'name': name,
    'date': date?.toIso8601String(),
    'number': number,
    'mealType': mealType?.name,
    'hash': hash,
    'evidence': evidence,
    'source': source,
    'sources': sources,
    'warnings': warnings,
    'duplicates': duplicates.map((match) => match.toJson()).toList(),
    if (originalReadable != null) 'originalReadable': originalReadable,
    'requiresReview': requiresReview,
    'multiple': multiple,
    'checked': checked,
    'error': error,
  };

  factory IntakeDraft.fromJson(Map<String, dynamic> json) => IntakeDraft(
    path: json['path'] as String,
    isInvoice: json['isInvoice'] as bool,
    amountCents: json['amountCents'] as int?,
    deliveryCents: json['deliveryCents'] as int?,
    billableCents: json['billableCents'] as int?,
    name: json['name'] as String? ?? '',
    date: DateTime.tryParse(json['date'] as String? ?? ''),
    number: json['number'] as String? ?? '',
    mealType: DateFormatter.mealTimeFromString(json['mealType'] as String?),
    hash: json['hash'] as String? ?? '',
    evidence: json['evidence'] as String? ?? '',
    source: json['source'] as String? ?? '本机识别',
    sources: Map<String, String>.from(json['sources'] as Map? ?? {}),
    warnings: List<String>.from(json['warnings'] as List? ?? []),
    duplicates: [
      for (final row in json['duplicates'] as List? ?? [])
        IntakeDuplicate.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    originalReadable: json['originalReadable'] as bool?,
    requiresReview: json['requiresReview'] == true,
    multiple: json['multiple'] == true,
    checked: json['checked'] == true,
    error: json['error'] as String?,
  );
}
