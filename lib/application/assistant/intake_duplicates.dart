import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';

import 'intake.dart';

Future<String> intakeDigest(String path) async {
  final file = File(path);
  if (await file.length() == 0) return '';
  return (await sha256.bind(file.openRead()).first).toString();
}

/// Reuse the manual ledger rules and cache only within one preview pass.
/// Number/amount conflicts always require review, even for matching images.
class IntakeDuplicates {
  final _ledger = DuplicateDetectionService();

  Future<List<IntakeDraft>> check(
    List<IntakeDraft> drafts, {
    required List<Order> orders,
    required List<Invoice> invoices,
    bool Function()? stopped,
  }) async {
    final checked = <IntakeDraft>[];
    for (var index = 0; index < drafts.length; index++) {
      if (stopped?.call() == true) break;
      final item = drafts[index];
      if (item.hash.isEmpty) {
        checked.add(item.copyWith(duplicates: const [], checked: false));
        continue;
      }
      String currentHash;
      try {
        currentHash = await intakeDigest(item.path);
      } on FileSystemException {
        currentHash = '';
      }
      if (currentHash != item.hash) {
        checked.add(
          item.copyWith(
            hash: '',
            error: '原件已变更或无法读取，请重新选择',
            checked: false,
            duplicates: const [],
          ),
        );
        continue;
      }
      final matches = await ledgerMatches(
        item,
        orders: orders,
        invoices: invoices,
      );
      checked.add(
        item.copyWith(
          duplicates: [...matches, ...withinBatch(drafts, index)],
          checked: true,
        ),
      );
    }
    return checked;
  }

  /// Also supports a field-only lookup without an attachment. Saving still
  /// goes through check(), including a fresh digest and stale-file check.
  Future<List<IntakeDuplicate>> ledgerMatches(
    IntakeDraft item, {
    required List<Order> orders,
    required List<Invoice> invoices,
  }) async {
    final amount = (item.amountCents ?? 0) / 100;
    final date = item.date?.toIso8601String();
    final ledger = item.isInvoice
        ? await _ledger.checkInvoice(
            attachmentPath: item.path,
            sellerName: item.name,
            invoiceNumber: item.number,
            invoiceDate: date,
            amount: amount,
            existingOrders: orders,
            existingInvoices: invoices,
          )
        : await _ledger.checkOrder(
            attachmentPath: item.path,
            merchant: item.name,
            orderNumber: item.number,
            orderDate: date,
            amount: amount,
            existingOrders: orders,
            existingInvoices: invoices,
          );

    // One actionable warning per record, strongest evidence first.
    final seen = <(DuplicateRecordType, int?, String)>{};
    final matches = <IntakeDuplicate>[];
    for (final match in [
      ...ledger.identicalAttachments,
      ...ledger.sameReferences,
      ...ledger.suspectedFields,
    ]) {
      final record = match.record;
      if (!seen.add((record.type, record.id, record.attachmentPath))) {
        continue;
      }
      final invoice = record.type == DuplicateRecordType.invoice;
      final conflict =
          item.amountCents != null &&
          (record.amount * 100).round() != item.amountCents;
      matches.add(
        IntakeDuplicate(
          rule: match.rule,
          reason: _reason(match.rule, invoice != item.isInvoice, conflict),
          ledgerId: record.id,
          isInvoice: invoice,
        ),
      );
    }
    return matches;
  }

  static String _text(String s) =>
      s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  static String _reason(
    DuplicateRule rule,
    bool differentType,
    bool differentAmount,
  ) => switch (rule) {
    DuplicateRule.identicalAttachment when differentType => '同一附件被用作不同类型的单据',
    DuplicateRule.identicalAttachment when differentAmount => '同一附件的金额不同',
    DuplicateRule.identicalAttachment => '附件内容相同',
    DuplicateRule.sameReference when differentAmount => '同号但金额不同',
    DuplicateRule.sameReference => '单号相同',
    DuplicateRule.suspectedFields => '名称、日期与金额相同，疑似重复',
  };

  static Iterable<IntakeDuplicate> withinBatch(
    List<IntakeDraft> batch,
    int index,
  ) sync* {
    final item = batch[index];
    for (var i = 0; i < batch.length; i++) {
      if (i == index) continue;
      final other = batch[i];
      final sameKind = item.isInvoice == other.isInvoice;
      final sameNumber = _text(item.number) == _text(other.number);
      final sameName = _text(item.name) == _text(other.name);
      final sameDate =
          item.date?.year == other.date?.year &&
          item.date?.month == other.date?.month &&
          item.date?.day == other.date?.day;
      final sameAmount = item.amountCents == other.amountCents;
      DuplicateRule rule;
      if (item.hash.isNotEmpty && item.hash == other.hash) {
        if (i > index &&
            sameKind &&
            sameNumber &&
            sameName &&
            sameDate &&
            sameAmount &&
            item.mealType == other.mealType &&
            item.deliveryCents == other.deliveryCents &&
            item.billableCents == other.billableCents) {
          continue;
        }
        rule = DuplicateRule.identicalAttachment;
      } else if (sameKind && sameNumber && _text(item.number).isNotEmpty) {
        rule = DuplicateRule.sameReference;
      } else if (sameKind &&
          sameName &&
          item.name.trim().isNotEmpty &&
          sameDate &&
          item.date != null &&
          sameAmount &&
          (item.amountCents ?? 0) > 0) {
        rule = DuplicateRule.suspectedFields;
      } else {
        continue;
      }
      yield IntakeDuplicate(
        rule: rule,
        reason: _reason(
          rule,
          !sameKind,
          !sameAmount && item.amountCents != null && other.amountCents != null,
        ),
        batchIndex: i,
        isInvoice: other.isInvoice,
      );
    }
  }
}
