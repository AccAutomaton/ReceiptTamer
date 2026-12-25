import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/daily_meal_details.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/archived_meal_details.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';

void main() {
  test('跨月合开含配送费，重读明细保留分摊尾差和实际合计', () async {
    const orders = {
      1: Order(id: 1, amount: 20, orderDate: '2026-12-31', mealTime: 'lunch'),
      2: Order(id: 2, amount: 20, orderDate: '2027-01-02', mealTime: 'dinner'),
    };
    for (final skip in [true, false]) {
      final rows = await MealDetailsExportService.prepareDailyMealDetails(
        invoices: const [Invoice(id: 1, totalAmount: 36.01)],
        getOrderIdsForInvoice: (_) async => [2, 1],
        getOrderById: (id) async => orders[id],
        fillMissingDates: !skip,
      );
      final sheet = ArchivedMealDetails.decode(
        MealDetailsExportService.buildExcelBytes(
          items: rows,
          skipEmptyDays: skip,
        ),
      );
      expect(sheet.rows, hasLength(skip ? 2 : 3));
      expect(sheet.rows.first.lunchInvoice, 18.01);
      expect(sheet.rows.last.dinnerInvoice, 18);
      expect(sheet.totalPaid, 40);
      expect(sheet.totalInvoice, 36.01);
    }
  });

  test('预览快照和工作簿使用相同的空日期规则和逐餐金额', () {
    final rows = [
      const DailyMealDetails(
        date: '2026-05-21',
        lunchPaid: 21,
        lunchInvoice: 18.3,
      ),
      const DailyMealDetails(date: '2026-05-22'),
      const DailyMealDetails(
        date: '2026-05-23',
        dinnerPaid: 12.5,
        dinnerInvoice: 11.4,
      ),
    ];
    for (final skip in [false, true]) {
      final preview = MealDetailsSheet(rows, skipEmptyDays: skip);
      final bytes = MealDetailsExportService.buildExcelBytes(
        items: rows,
        skipEmptyDays: skip,
      );
      final reopened = ArchivedMealDetails.decode(bytes);
      expect(reopened.rows, preview.rows);
      expect(reopened.totals, preview.totals);
      final workbook = ZipDecoder().decodeBytes(bytes);
      final shared = _readZipText(workbook, 'xl/sharedStrings.xml');
      expect(shared.contains('2026年05月22日'), !skip);
      expect(preview.rows.length, skip ? 2 : 3);
      expect(preview.totals.lunchInvoice, 18.3);
      expect(preview.totals.dinnerPaid, 12.5);
      expect(preview.totalPaid, 33.5);
      expect(preview.totalInvoice, closeTo(29.7, .001));
      expect(() => preview.rows.clear(), throwsUnsupportedError);
      final xml = _readZipText(workbook, 'xl/worksheets/sheet1.xml');
      expect(xml, contains('33.5'));
      expect(xml, contains('29.7'));
      // Alter a stored total without changing its component amounts.
      final changed = xml.replaceFirst('33.5', '33.6');
      workbook.addFile(ArchiveFile.string('xl/worksheets/sheet1.xml', changed));
      final damaged = ZipEncoder().encode(workbook);
      expect(() => ArchivedMealDetails.decode(damaged), throwsFormatException);
    }
  });

  test('builds project-style meal details xlsx bytes', () {
    final bytes = MealDetailsExportService.buildExcelBytes(
      items: const [
        DailyMealDetails(
          date: '2026-05-21',
          breakfastPaid: 10,
          breakfastInvoice: 9.5,
          lunchPaid: 22.34,
          lunchInvoice: 20,
        ),
      ],
    );

    expect(bytes, isNotEmpty);

    final archive = ZipDecoder().decodeBytes(bytes);
    final workbookXml = _readZipText(archive, 'xl/workbook.xml');
    final sharedStringsXml = _readZipText(archive, 'xl/sharedStrings.xml');
    final sheetXml = _readZipText(archive, 'xl/worksheets/sheet1.xml');
    final stylesXml = _readZipText(archive, 'xl/styles.xml');

    expect(workbookXml, contains('用餐明细'));
    expect(sharedStringsXml, contains('日期'));
    expect(sharedStringsXml, contains('早餐实付'));
    expect(sharedStringsXml, contains('2026年05月21日'));
    expect(sharedStringsXml, contains('总计'));
    expect(sheetXml, contains('22.34'));
    expect(stylesXml, contains('horizontal="center"'));
    expect(stylesXml, contains('horizontal="right"'));
    expect(stylesXml, contains('numFmtId="2"'));
  });
}

String _readZipText(Archive archive, String name) {
  return utf8.decode(
    archive.files.singleWhere((file) => file.name == name).content,
  );
}
