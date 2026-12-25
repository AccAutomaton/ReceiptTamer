import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

typedef ExportAttachmentIssue = ({int id, String name, String detail});

class ExportAttachmentIssues {
  const ExportAttachmentIssues(this.title, this.items);

  final String title;
  final List<ExportAttachmentIssue> items;

  static ExportAttachmentIssues? from(Object error) {
    if (error is InvalidMealDetailsOrders) {
      return ExportAttachmentIssues(error.toString(), [
        for (final (:order, :fields) in error.issues)
          if (order.id case final id? when id > 0)
            (
              id: id,
              name: order.shopName.trim().isEmpty ? '未命名店铺' : order.shopName,
              detail: [
                '请核对${fields.join('、')}',
                if (order.orderNumber.trim().isNotEmpty) order.orderNumber,
                if (order.amount.isFinite)
                  DateFormatter.formatAmount(order.amount),
              ].join(' · '),
            ),
      ]);
    }
    if (error is MealProofAttachmentUnavailableException) {
      final title = error.cause == null
          ? '${error.orders.length} 笔订单截图缺失或损坏'
          : '${error.orders.length} 笔订单截图无法读取';
      return ExportAttachmentIssues(title, [
        for (final order in error.orders)
          if (order.id case final id? when id > 0)
            (
              id: id,
              name: order.shopName.trim().isEmpty ? '未命名店铺' : order.shopName,
              detail: _detail(order.amount, order.orderDate, order.orderNumber),
            ),
      ]);
    }
    if (error is InvoiceAttachmentUnavailableException) {
      final title = error.cause == null
          ? '${error.invoices.length} 张发票附件缺失或损坏'
          : '${error.invoices.length} 张发票附件无法读取';
      return ExportAttachmentIssues(title, [
        for (final invoice in error.invoices)
          if (invoice.id case final id? when id > 0)
            (
              id: id,
              name: invoice.sellerName.trim().isEmpty
                  ? '未命名店铺'
                  : invoice.sellerName,
              detail: _detail(
                invoice.totalAmount,
                invoice.invoiceDate,
                invoice.invoiceNumber,
              ),
            ),
      ]);
    }
    return null;
  }

  static String _detail(double amount, String? date, String number) {
    final day = DateTime.tryParse(date ?? '');
    final summary = [
      DateFormatter.formatAmount(amount),
      if (day != null)
        DateFormatter.formatDisplay(day)
      else if (date != null && date.isNotEmpty)
        date,
    ].join(' · ');
    final identifier = number.trim();
    return identifier.isEmpty ? summary : '$summary\n$identifier';
  }
}

Future<int?> chooseExportAttachment(
  BuildContext context,
  List<ExportAttachmentIssue> issues, {
  String? title,
}) async {
  if (issues.isEmpty) return null;
  if (title == null && issues.length == 1) return issues.single.id;
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassContentBottomSheet<int>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => ListView.builder(
      shrinkWrap: true,
      itemCount: issues.length + (title == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (title != null && index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          );
        }
        final issue = issues[title == null ? index : index - 1];
        return HyperPreference(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          title: Text(issue.name),
          detail: Text(issue.detail),
          trailing: const HyperIcon(Icons.chevron_right),
          onTap: () => Navigator.pop(sheet, issue.id),
        );
      },
    ),
  );
}
