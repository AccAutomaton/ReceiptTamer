import 'dart:io';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/daily_meal_details.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/invoice_proration_util.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart';

/// Keep the original orders so the result page can link to their editors.
final class InvalidMealDetailsOrders implements Exception {
  InvalidMealDetailsOrders(this.issues);

  final List<({Order order, List<String> fields})> issues;

  @override
  String toString() {
    final fields = issues.expand((issue) => issue.fields).toSet();
    return '${issues.length} 笔订单的${fields.join('、')}需核对';
  }
}

int _cents(double value) => (value * 100).round();

/// 本次生成的只读明细，工作簿与预览共用相同的日期范围、分摊值和逐列合计。
class MealDetailsSheet {
  static const columns = [
    '日期',
    '早餐实付',
    '早餐发票',
    '午餐实付',
    '午餐发票',
    '晚餐实付',
    '晚餐发票',
    '实付总额',
    '发票总额',
  ];

  MealDetailsSheet(List<DailyMealDetails> items, {bool skipEmptyDays = false})
    : rows = List.unmodifiable(
        skipEmptyDays ? items.where((day) => day.hasAnyMeal) : items,
      ) {
    if (rows.isEmpty) throw ArgumentError('No items to export after filtering');
  }

  final List<DailyMealDetails> rows;
  double _sum(double Function(DailyMealDetails) value) =>
      rows.fold<int>(0, (sum, row) => sum + _cents(value(row))) / 100;

  late final totals = DailyMealDetails(
    date: '总计',
    breakfastPaid: _sum((it) => it.breakfastPaid),
    breakfastInvoice: _sum((it) => it.breakfastInvoice),
    lunchPaid: _sum((it) => it.lunchPaid),
    lunchInvoice: _sum((it) => it.lunchInvoice),
    dinnerPaid: _sum((it) => it.dinnerPaid),
    dinnerInvoice: _sum((it) => it.dinnerInvoice),
  );

  late final totalPaid = _sum((it) => it.totalPaid);
  late final totalInvoice = _sum((it) => it.totalInvoice);
}

/// Meal details export service
/// Generates Excel spreadsheet with daily meal expense breakdown
class MealDetailsExportService {
  /// Prepare daily meal details from selected invoices and their orders
  /// Groups orders by date and meal time, applies invoice amount proration
  /// When [fillMissingDates] is true, fills all dates between first and last order date
  static Future<List<DailyMealDetails>> prepareDailyMealDetails({
    required List<Invoice> invoices,
    required Future<List<int>> Function(int) getOrderIdsForInvoice,
    required Future<Order?> Function(int) getOrderById,
    bool fillMissingDates = false,
  }) async {
    // Map to store daily amounts: date -> mealTime -> {paid, invoice}
    final dailyAmounts = <String, Map<String, _MealAmount>>{};
    final invoiceIdByOrder = <int, int>{};
    final processedInvoiceIds = <int>{};
    final issues = <({Order order, List<String> fields})>[];
    var expectedPaid = 0;
    var expectedInvoice = 0;

    for (final invoice in invoices) {
      if (invoice.id == null) throw const LedgerChanged();
      if (!processedInvoiceIds.add(invoice.id!)) continue;

      final orderIds = (await getOrderIdsForInvoice(invoice.id!)).toSet();
      if (orderIds.isEmpty) throw const LedgerChanged();
      if (!invoice.totalAmount.isFinite || invoice.totalAmount <= 0) {
        throw const InvalidProrationException();
      }
      expectedInvoice += _cents(invoice.totalAmount);

      // Get all orders for this invoice
      final orders = <Order>[];
      for (final orderId in orderIds) {
        final previousInvoiceId = invoiceIdByOrder[orderId];
        if (previousInvoiceId != null && previousInvoiceId != invoice.id) {
          throw StateError(
            '订单 $orderId 同时关联发票 $previousInvoiceId 与 ${invoice.id}',
          );
        }
        invoiceIdByOrder[orderId] = invoice.id!;

        final order = await getOrderById(orderId);
        if (order == null || order.id != orderId) throw const LedgerChanged();
        final date = DateFormatter.parseReceiptTimestamp(order.orderDate ?? '');
        final fields = [
          if (date == null ||
              DateFormatter.formatStorage(date) != order.orderDate)
            '日期',
          if (DateFormatter.mealTimeFromString(order.mealTime) == null) '用餐时段',
          if (!order.amount.isFinite || order.amount <= 0) '实付金额',
        ];
        if (fields.isNotEmpty) {
          issues.add((order: order, fields: fields));
          continue;
        }
        expectedPaid += _cents(order.amount);
        orders.add(order);
      }
      // Never allocate part of an invoice. Still collect every invalid order.
      if (issues.isNotEmpty) continue;

      // Use shared proration utility
      final prorationResult = InvoiceProrationUtil.calculate(
        invoice: invoice,
        orders: orders,
      );

      // Distribute amounts to dates and meal times
      for (final proratedOrder in prorationResult.orderAmounts) {
        final order = proratedOrder.order;
        final orderDate = order.orderDate!;

        final paidAmount = order.amount;
        final invoiceAmount = proratedOrder.proratedInvoiceAmount;

        final mealTime = order.mealTime!;

        // Initialize date entry if not exists
        dailyAmounts.putIfAbsent(
          orderDate,
          () => {
            'breakfast': _MealAmount(),
            'lunch': _MealAmount(),
            'dinner': _MealAmount(),
          },
        );

        // Add amounts to appropriate meal time
        dailyAmounts[orderDate]![mealTime]!.add(paidAmount, invoiceAmount);
      }
    }
    if (issues.isNotEmpty) throw InvalidMealDetailsOrders(issues);

    // If fillMissingDates is true, fill all dates between first and last
    if (fillMissingDates && dailyAmounts.isNotEmpty) {
      final sortedDates = dailyAmounts.keys.toList()..sort();
      final firstDate = DateTime.parse('${sortedDates.first}T00:00Z');
      final lastDate = DateTime.parse('${sortedDates.last}T00:00Z');

      // Fill all dates in between
      for (
        var date = firstDate;
        !date.isAfter(lastDate);
        date = date.add(const Duration(days: 1))
      ) {
        final dateStr = DateFormatter.formatStorage(date);
        dailyAmounts.putIfAbsent(
          dateStr,
          () => {
            'breakfast': _MealAmount(),
            'lunch': _MealAmount(),
            'dinner': _MealAmount(),
          },
        );
      }
    }

    // Convert to DailyMealDetails list
    final details = dailyAmounts.entries.map((entry) {
      final date = entry.key;
      final meals = entry.value;
      final breakfast = meals['breakfast'] ?? _MealAmount();
      final lunch = meals['lunch'] ?? _MealAmount();
      final dinner = meals['dinner'] ?? _MealAmount();

      return DailyMealDetails(
        date: date,
        breakfastPaid: breakfast.paid,
        breakfastInvoice: breakfast.invoice,
        lunchPaid: lunch.paid,
        lunchInvoice: lunch.invoice,
        dinnerPaid: dinner.paid,
        dinnerInvoice: dinner.invoice,
      );
    }).toList();

    // Sort by date ascending
    details.sort((a, b) => a.date.compareTo(b.date));

    // Delivery fees can make paid and invoiced totals differ. Reconcile each
    // against its own source, after applying the workbook's empty-day filter.
    if (details.isNotEmpty) {
      final sheet = MealDetailsSheet(details, skipEmptyDays: !fillMissingDates);
      if (_cents(sheet.totalPaid) != expectedPaid ||
          _cents(sheet.totalInvoice) != expectedInvoice) {
        throw const InvalidProrationException();
      }
    }
    return details;
  }

  /// Generate Excel file for meal details
  static Future<MealDetailsSheet> generateExcel({
    required List<DailyMealDetails> items,
    required String outputPath,
    bool skipEmptyDays = false,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('Items list cannot be empty');
    }

    logService.i(LogConfig.moduleFile, '开始生成用餐明细Excel，共 ${items.length} 项');

    try {
      final details = MealDetailsSheet(items, skipEmptyDays: skipEmptyDays);
      final bytes = _buildWorkbook(details);
      final file = File(outputPath);
      await file.writeAsBytes(bytes);

      logService.diag(LogConfig.moduleFile, '文件大小', '${bytes.length} bytes');
      logService.i(LogConfig.moduleFile, '用餐明细Excel已导出');
      return details;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleFile, '用餐明细Excel导出失败', e, stackTrace);
      rethrow;
    }
  }

  /// Build Excel bytes for meal details.
  static List<int> buildExcelBytes({
    required List<DailyMealDetails> items,
    bool skipEmptyDays = false,
  }) {
    if (items.isEmpty) {
      throw ArgumentError('Items list cannot be empty');
    }

    return _buildWorkbook(
      MealDetailsSheet(items, skipEmptyDays: skipEmptyDays),
    );
  }

  static List<int> _buildWorkbook(MealDetailsSheet details) {
    final displayItems = details.rows;
    final workbook = Workbook();
    try {
      final sheet = workbook.worksheets[0];
      sheet.name = '用餐明细';

      // Set column widths.
      sheet.getRangeByIndex(1, 1).columnWidth = 18; // 日期
      sheet.getRangeByIndex(1, 2).columnWidth = 12; // 早餐实付
      sheet.getRangeByIndex(1, 3).columnWidth = 12; // 早餐发票
      sheet.getRangeByIndex(1, 4).columnWidth = 12; // 午餐实付
      sheet.getRangeByIndex(1, 5).columnWidth = 12; // 午餐发票
      sheet.getRangeByIndex(1, 6).columnWidth = 12; // 晚餐实付
      sheet.getRangeByIndex(1, 7).columnWidth = 12; // 晚餐发票
      sheet.getRangeByIndex(1, 8).columnWidth = 12; // 实付总额
      sheet.getRangeByIndex(1, 9).columnWidth = 12; // 发票总额

      // Create header row.
      for (final (index, label) in MealDetailsSheet.columns.indexed) {
        _setHeaderValue(sheet, 1, index + 1, label);
      }

      for (var i = 0; i <= displayItems.length; i++) {
        final summary = i == displayItems.length;
        final item = summary ? details.totals : displayItems[i];
        final row = i + 2;
        _setCellValue(sheet, row, 1, item.dateDisplay);
        _setAmountValue(sheet, row, 2, item.breakfastPaid);
        _setAmountValue(sheet, row, 3, item.breakfastInvoice);
        _setAmountValue(sheet, row, 4, item.lunchPaid);
        _setAmountValue(sheet, row, 5, item.lunchInvoice);
        _setAmountValue(sheet, row, 6, item.dinnerPaid);
        _setAmountValue(sheet, row, 7, item.dinnerInvoice);
        _setAmountValue(
          sheet,
          row,
          8,
          summary ? details.totalPaid : item.totalPaid,
        );
        _setAmountValue(
          sheet,
          row,
          9,
          summary ? details.totalInvoice : item.totalInvoice,
        );
      }

      return workbook.saveAsStream();
    } finally {
      workbook.dispose();
    }
  }

  /// Set header cell value with bold style
  static void _setHeaderValue(
    Worksheet sheet,
    int rowIndex,
    int colIndex,
    String value,
  ) {
    final cell = sheet.getRangeByIndex(rowIndex, colIndex);
    cell.setText(value);
    cell.cellStyle.bold = true;
    cell.cellStyle.hAlign = HAlignType.center;
  }

  /// Set cell value
  static void _setCellValue(
    Worksheet sheet,
    int rowIndex,
    int colIndex,
    String value,
  ) {
    final cell = sheet.getRangeByIndex(rowIndex, colIndex);
    cell.setText(value);
    cell.cellStyle.hAlign = HAlignType.center;
  }

  /// Set amount cell value (numeric format with 2 decimal places)
  static void _setAmountValue(
    Worksheet sheet,
    int rowIndex,
    int colIndex,
    double amount,
  ) {
    final cell = sheet.getRangeByIndex(rowIndex, colIndex);
    cell.setNumber(_cents(amount) / 100);
    cell.numberFormat = '0.00';
    cell.cellStyle.hAlign = HAlignType.right;
  }
}

/// Helper class to store paid and invoice amounts for a meal
class _MealAmount {
  int _paidCents = 0;
  int _invoiceCents = 0;
  double get paid => _paidCents / 100;
  double get invoice => _invoiceCents / 100;
  void add(double paid, double invoice) {
    _paidCents += (paid * 100).round();
    _invoiceCents += (invoice * 100).round();
  }
}
