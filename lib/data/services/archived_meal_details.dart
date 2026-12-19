import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/daily_meal_details.dart';
import 'meal_details_export_service.dart';

/// Read the immutable export, even if its receipts have since been edited.
/// This is deliberately a reader for the app's nine-column report only.
abstract final class ArchivedMealDetails {
  static const _limit = 16 * 1024 * 1024;

  static Future<MealDetailsSheet> read(String path) => Isolate.run(() {
    final file = File(path);
    if (file.lengthSync() > _limit) throw const FormatException('表格过大');
    return decode(file.readAsBytesSync());
  });

  static MealDetailsSheet decode(List<int> bytes) {
    final book = ZipDecoder().decodeBytes(bytes);
    XmlDocument document(String path) {
      final part = book.findFile(path);
      if (part == null || part.size > _limit) {
        throw const FormatException('无法读取工作簿');
      }
      return XmlDocument.parse(utf8.decode(part.content));
    }

    final labels = document('xl/sharedStrings.xml')
        .findAllElements('si')
        .map((cell) => cell.innerText)
        .toList(growable: false);
    final rows = document(
      'xl/worksheets/sheet1.xml',
    ).findAllElements('row').toList(growable: false);
    if (rows.length < 3) throw const FormatException('缺少用餐明细');

    List<String> values(int row) {
      final cells = rows[row].findElements('c').toList(growable: false);
      if (cells.length != MealDetailsSheet.columns.length) {
        throw const FormatException('用餐明细列数不符');
      }
      return List.generate(cells.length, (col) {
        final cell = cells[col];
        final address = '${String.fromCharCode(65 + col)}${row + 1}';
        if (cell.getAttribute('r') != address || cell.getElement('f') != null) {
          throw const FormatException('不支持的单元格');
        }
        final content = cell.getElement('v')?.innerText ?? '';
        if (col != 0 && row != 0 && cell.getAttribute('t') == 'n') {
          return content;
        }
        final index = int.tryParse(content);
        if (cell.getAttribute('t') != 's' ||
            index == null ||
            index < 0 ||
            index >= labels.length) {
          throw const FormatException('无法读取单元格');
        }
        return labels[index];
      });
    }

    final header = values(0);
    if (!header.asMap().entries.every(
      (e) => e.value == MealDetailsSheet.columns[e.key],
    )) {
      throw const FormatException('表头与用餐明细不符');
    }
    void verify(double actual, double stored) {
      if (!actual.isFinite || (actual - stored).abs() > 0.000001) {
        throw const FormatException('用餐明细合计不符');
      }
    }

    final days = <DailyMealDetails>[];
    for (int index = 1; index < rows.length; index++) {
      final cells = values(index);
      final amounts = cells.skip(1).map(double.parse).toList(growable: false);
      if (amounts.any((amount) => !amount.isFinite)) {
        throw const FormatException('金额无效');
      }
      final [bp, bi, lp, li, dp, di, paid, invoice] = amounts;
      if (index == rows.length - 1) {
        if (cells.first != '总计') throw const FormatException('缺少总计');
        final sheet = MealDetailsSheet(days);
        final total = sheet.totals;
        verify(total.breakfastPaid, bp);
        verify(total.breakfastInvoice, bi);
        verify(total.lunchPaid, lp);
        verify(total.lunchInvoice, li);
        verify(total.dinnerPaid, dp);
        verify(total.dinnerInvoice, di);
        verify(sheet.totalPaid, paid);
        verify(sheet.totalInvoice, invoice);
        return sheet;
      }
      final date = cells.first
          .replaceAll(RegExp('[年月]'), '-')
          .replaceAll('日', '');
      final time = DateTime.tryParse(date);
      if (time == null || date != time.toIso8601String().split('T').first) {
        throw const FormatException('用餐日期无效');
      }
      final day = DailyMealDetails(
        date: date,
        breakfastPaid: bp,
        breakfastInvoice: bi,
        lunchPaid: lp,
        lunchInvoice: li,
        dinnerPaid: dp,
        dinnerInvoice: di,
      );
      verify(day.totalPaid, paid);
      verify(day.totalInvoice, invoice);
      days.add(day);
    }
    throw const FormatException('缺少总计');
  }
}
