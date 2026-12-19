import 'package:sqflite/sqflite.dart';

import '../../models/invoice.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/log_service.dart';
import '../../../core/services/log_config.dart';
import '../../../core/models/ledger_month_summary.dart';

/// Invoice table data access object
/// Handles all CRUD operations for the invoices table
/// Note: Order relationships are managed through invoice_order_relations table
class InvoiceTable {
  final DatabaseExecutor database;

  InvoiceTable({required this.database});

  static const String _validInvoiceIdWithOrderSubquery =
      'SELECT DISTINCT r.${AppConstants.colInvoiceId} '
      'FROM ${AppConstants.invoiceOrderRelationsTable} r '
      'INNER JOIN ${AppConstants.ordersTable} o '
      'ON r.${AppConstants.colOrderId} = o.${AppConstants.colId}';

  /// Keep list grouping and date filtering on one definition: a valid invoice
  /// date wins, otherwise the record's collection time is its ledger date.
  static const String _ledgerDateExpression =
      "COALESCE(date(NULLIF(trim(${AppConstants.colInvoiceDate}), '')), "
      "date(NULLIF(trim(${AppConstants.colCreatedAt}), '')))";

  static String _paginationClause({int? limit, int? offset}) {
    if (limit == null && offset == null) return '';

    final effectiveLimit = limit ?? -1;
    if (offset == null) return 'LIMIT $effectiveLimit';
    return 'LIMIT $effectiveLimit OFFSET $offset';
  }

  /// Insert a new invoice into the database
  Future<int> insert(Invoice invoice) async {
    try {
      final id = await database.insert(
        AppConstants.invoicesTable,
        invoice.toJson(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      logService.i(
        LogConfig.moduleDb,
        '发票已插入: id=$id, invoiceNum="${invoice.invoiceNumber}", amount=${invoice.totalAmount}',
      );
      return id;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '发票插入失败', e, stackTrace);
      rethrow;
    }
  }

  /// Update an existing invoice in the database
  Future<int> update(Invoice invoice) async {
    try {
      final count = await database.update(
        AppConstants.invoicesTable,
        invoice.toJson(),
        where: '${AppConstants.colId} = ?',
        whereArgs: [invoice.id],
      );
      logService.i(
        LogConfig.moduleDb,
        '发票已更新: id=${invoice.id}, rowsAffected=$count',
      );
      return count;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '发票更新失败', e, stackTrace);
      rethrow;
    }
  }

  /// Delete an invoice by ID
  Future<int> delete(int id) async {
    try {
      final count = await database.delete(
        AppConstants.invoicesTable,
        where: '${AppConstants.colId} = ?',
        whereArgs: [id],
      );
      logService.i(LogConfig.moduleDb, '发票已删除: id=$id, rowsAffected=$count');
      return count;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '发票删除失败', e, stackTrace);
      rethrow;
    }
  }

  /// Delete all invoices
  Future<int> deleteAll() async {
    try {
      final count = await database.delete(AppConstants.invoicesTable);
      logService.i(LogConfig.moduleDb, '所有发票已删除: count=$count');
      return count;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '删除所有发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get an invoice by ID
  Future<Invoice?> getById(int id) async {
    try {
      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        where: '${AppConstants.colId} = ?',
        whereArgs: [id],
        limit: 1,
      );

      if (maps.isEmpty) return null;
      return Invoice.fromJson(maps.first);
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取发票失败: id=$id', e, stackTrace);
      rethrow;
    }
  }

  Future<List<Invoice>> getByIds(List<int> ids) async {
    final unique = ids.toSet().toList(growable: false);
    final invoices = <Invoice>[];
    for (var offset = 0; offset < unique.length; offset += 500) {
      final chunk = unique.skip(offset).take(500).toList();
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await database.query(
        AppConstants.invoicesTable,
        where: '${AppConstants.colId} IN ($placeholders)',
        whereArgs: chunk,
      );
      invoices.addAll(rows.map(Invoice.fromJson));
    }
    return invoices;
  }

  /// Get all invoices, ordered by creation date (newest first)
  Future<List<Invoice>> getAll({int? limit, int? offset}) async {
    try {
      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        orderBy: '${AppConstants.colCreatedAt} DESC',
        limit: limit,
        offset: offset,
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取所有发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get recently collected invoices, ordered by creation time.
  Future<List<Invoice>> getRecentlyCreated({int limit = 10}) async {
    try {
      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        orderBy:
            '${AppConstants.colCreatedAt} DESC, ${AppConstants.colId} DESC',
        limit: limit,
      );

      return maps.map(Invoice.fromJson).toList(growable: false);
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取最近收录发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Return a lightweight month index without loading every invoice model.
  Future<List<LedgerMonthSummary>> getMonthSummaries() async {
    try {
      final rows = await database.rawQuery(
        "SELECT COALESCE(strftime('%Y-%m', i.${AppConstants.colInvoiceDate}), "
        "strftime('%Y-%m', i.${AppConstants.colCreatedAt})) AS month_key, "
        'COUNT(*) AS item_count, '
        'COALESCE(SUM(i.${AppConstants.colTotalAmount}), 0) AS total_amount, '
        'COUNT(CASE WHEN i.${AppConstants.colId} IN ($_validInvoiceIdWithOrderSubquery) THEN 1 END) AS linked_item_count '
        'FROM ${AppConstants.invoicesTable} i '
        'GROUP BY month_key ORDER BY month_key DESC',
      );

      return rows
          .where((row) => (row['month_key'] as String?)?.isNotEmpty ?? false)
          .map(
            (row) => LedgerMonthSummary(
              monthKey: row['month_key'] as String,
              itemCount: (row['item_count'] as num).toInt(),
              totalAmount: (row['total_amount'] as num).toDouble(),
              linkedItemCount: (row['linked_item_count'] as num).toInt(),
            ),
          )
          .toList(growable: false);
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取发票月份汇总失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get invoices by order ID (through relation table)
  Future<List<Invoice>> getByOrderId(
    int orderId, {
    int? limit,
    int? offset,
  }) async {
    try {
      final paginationClause = _paginationClause(limit: limit, offset: offset);
      final List<Map<String, dynamic>> maps = await database.rawQuery(
        '''
        SELECT i.* FROM ${AppConstants.invoicesTable} i
        INNER JOIN ${AppConstants.invoiceOrderRelationsTable} r
        ON i.${AppConstants.colId} = r.${AppConstants.colInvoiceId}
        WHERE r.${AppConstants.colOrderId} = ?
        ORDER BY i.${AppConstants.colCreatedAt} DESC
        $paginationClause
        ''',
        [orderId],
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(
        LogConfig.moduleDb,
        '按订单ID获取发票失败: orderId=$orderId',
        e,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Get invoices by invoice number (exact match)
  Future<List<Invoice>> getByInvoiceNumber(String invoiceNumber) async {
    try {
      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        where: '${AppConstants.colInvoiceNumber} = ?',
        whereArgs: [invoiceNumber],
        orderBy: '${AppConstants.colCreatedAt} DESC',
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(
        LogConfig.moduleDb,
        '按发票号码获取发票失败: invoiceNumber="$invoiceNumber"',
        e,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Get invoices by invoice number (partial match)
  Future<List<Invoice>> searchByInvoiceNumber(String invoiceNumber) async {
    try {
      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        where: '${AppConstants.colInvoiceNumber} LIKE ?',
        whereArgs: ['%$invoiceNumber%'],
        orderBy: '${AppConstants.colCreatedAt} DESC',
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(
        LogConfig.moduleDb,
        '按发票号码搜索发票失败: invoiceNumber="$invoiceNumber"',
        e,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Get invoices by resolved ledger date range.
  Future<List<Invoice>> getByDateRange(DateTime start, DateTime end) async {
    try {
      // Format dates as 'yyyy-MM-dd' for comparison
      final startDate = _formatDate(start);
      final endDate = _formatDate(end);

      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        where: '$_ledgerDateExpression >= ? AND $_ledgerDateExpression <= ?',
        whereArgs: [startDate, endDate],
        orderBy:
            '$_ledgerDateExpression ASC, ${AppConstants.colCreatedAt} ASC, ${AppConstants.colId} ASC',
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '按日期范围获取发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Format DateTime to 'yyyy-MM-dd' string
  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  /// Get invoices whose resolved ledger date is today.
  Future<List<Invoice>> getTodayInvoices() async {
    try {
      final now = DateTime.now();
      final todayStr = _formatDate(now);

      final List<Map<String, dynamic>> maps = await database.query(
        AppConstants.invoicesTable,
        where: '$_ledgerDateExpression = ?',
        whereArgs: [todayStr],
        orderBy:
            '$_ledgerDateExpression DESC, ${AppConstants.colCreatedAt} DESC, ${AppConstants.colId} DESC',
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取今日发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get invoices whose resolved ledger date is in this month.
  Future<List<Invoice>> getThisMonthInvoices() async {
    final now = DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1);
    final endOfMonth = DateTime(
      now.year,
      now.month + 1,
      0,
    ); // Last day of month

    return getByDateRange(startOfMonth, endOfMonth);
  }

  /// Get invoices without linked orders (no relations in the relation table)
  Future<List<Invoice>> getWithoutOrders() async {
    try {
      final List<Map<String, dynamic>> maps = await database.rawQuery('''
        SELECT * FROM ${AppConstants.invoicesTable}
        WHERE ${AppConstants.colId} NOT IN (
          $_validInvoiceIdWithOrderSubquery
        )
        ORDER BY ${AppConstants.colCreatedAt} DESC
        ''');

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取未关联订单的发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get the total amount of all invoices
  Future<double> getTotalAmount() async {
    try {
      final result = await database.rawQuery(
        'SELECT SUM(${AppConstants.colTotalAmount}) as total FROM ${AppConstants.invoicesTable}',
      );

      if (result.isNotEmpty && result.first['total'] != null) {
        return (result.first['total'] as num).toDouble();
      }
      return 0.0;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取发票总金额失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get the total amount for a resolved ledger date range.
  Future<double> getTotalAmountByDateRange(DateTime start, DateTime end) async {
    try {
      final startDate = _formatDate(start);
      final endDate = _formatDate(end);

      final result = await database.rawQuery(
        'SELECT SUM(${AppConstants.colTotalAmount}) as total FROM ${AppConstants.invoicesTable} '
        'WHERE $_ledgerDateExpression >= ? AND $_ledgerDateExpression <= ?',
        [startDate, endDate],
      );

      if (result.isNotEmpty && result.first['total'] != null) {
        return (result.first['total'] as num).toDouble();
      }
      return 0.0;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '按日期范围获取发票总金额失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get invoice count
  Future<int> getCount() async {
    try {
      final result = await database.rawQuery(
        'SELECT COUNT(*) as count FROM ${AppConstants.invoicesTable}',
      );

      if (result.isNotEmpty && result.first['count'] != null) {
        return (result.first['count'] as int);
      }
      return 0;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取发票数量失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get invoice count by order ID (through relation table)
  Future<int> getCountByOrderId(int orderId) async {
    try {
      final result = await database.rawQuery(
        '''
        SELECT COUNT(*) as count
        FROM ${AppConstants.invoiceOrderRelationsTable} r
        INNER JOIN ${AppConstants.invoicesTable} i
        ON r.${AppConstants.colInvoiceId} = i.${AppConstants.colId}
        WHERE r.${AppConstants.colOrderId} = ?
        ''',
        [orderId],
      );

      if (result.isNotEmpty && result.first['count'] != null) {
        return (result.first['count'] as int);
      }
      return 0;
    } catch (e, stackTrace) {
      logService.e(
        LogConfig.moduleDb,
        '按订单ID获取发票数量失败: orderId=$orderId',
        e,
        stackTrace,
      );
      rethrow;
    }
  }

  /// Search invoices by multiple criteria
  /// Note: orderId filter uses the invoice_order_relations table
  Future<List<Invoice>> search({
    String? keyword,
    String? invoiceNumber,
    String? sellerName,
    int? orderId,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasLinkedOrder,
    int? limit,
    int? offset,
  }) async {
    try {
      final conditions = <String>[];
      final args = <dynamic>[];

      if (keyword != null && keyword.isNotEmpty) {
        conditions.add(
          '(${AppConstants.colInvoiceNumber} LIKE ? OR '
          '${AppConstants.colSellerName} LIKE ?)',
        );
        args
          ..add('%$keyword%')
          ..add('%$keyword%');
      }

      if (invoiceNumber != null && invoiceNumber.isNotEmpty) {
        conditions.add('${AppConstants.colInvoiceNumber} LIKE ?');
        args.add('%$invoiceNumber%');
      }

      if (sellerName != null && sellerName.isNotEmpty) {
        conditions.add('${AppConstants.colSellerName} LIKE ?');
        args.add('%$sellerName%');
      }

      if (minAmount != null) {
        conditions.add('${AppConstants.colTotalAmount} >= ?');
        args.add(minAmount);
      }

      if (maxAmount != null) {
        conditions.add('${AppConstants.colTotalAmount} <= ?');
        args.add(maxAmount);
      }

      if (startDate != null) {
        conditions.add('$_ledgerDateExpression >= ?');
        args.add(_formatDate(startDate));
      }

      if (endDate != null) {
        conditions.add('$_ledgerDateExpression <= ?');
        args.add(_formatDate(endDate));
      }

      // Handle orderId filter through relation table
      if (orderId != null) {
        conditions.add(
          '${AppConstants.colId} IN (SELECT ${AppConstants.colInvoiceId} FROM ${AppConstants.invoiceOrderRelationsTable} WHERE ${AppConstants.colOrderId} = ?)',
        );
        args.add(orderId);
      }

      // Handle hasLinkedOrder filter through relation table
      if (hasLinkedOrder == true) {
        conditions.add(
          '${AppConstants.colId} IN ($_validInvoiceIdWithOrderSubquery)',
        );
      } else if (hasLinkedOrder == false) {
        conditions.add(
          '${AppConstants.colId} NOT IN ($_validInvoiceIdWithOrderSubquery)',
        );
      }

      final whereClause = conditions.isNotEmpty
          ? 'WHERE ${conditions.join(' AND ')}'
          : '';
      final paginationClause = _paginationClause(limit: limit, offset: offset);
      final List<Map<String, dynamic>> maps = await database.rawQuery(
        'SELECT * FROM ${AppConstants.invoicesTable} $whereClause '
        'ORDER BY ${AppConstants.colCreatedAt} DESC '
        '$paginationClause',
        args,
      );

      return maps.map((map) => Invoice.fromJson(map)).toList();
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '搜索发票失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get invoices with their related order information (JOIN query through relation table)
  /// Returns one row per invoice-order pair, so an invoice with multiple orders will appear multiple times
  Future<List<Map<String, dynamic>>> getWithOrderInfo() async {
    try {
      final List<Map<String, dynamic>> maps = await database.rawQuery('''
        SELECT i.*, o.${AppConstants.colShopName}, o.${AppConstants.colAmount} as order_amount,
               o.${AppConstants.colOrderDate}, o.${AppConstants.colMealTime}, o.${AppConstants.colOrderNumber}
        FROM ${AppConstants.invoicesTable} i
        LEFT JOIN (
          SELECT r.${AppConstants.colInvoiceId}, r.${AppConstants.colOrderId}
          FROM ${AppConstants.invoiceOrderRelationsTable} r
          INNER JOIN ${AppConstants.ordersTable} linked_o
          ON r.${AppConstants.colOrderId} = linked_o.${AppConstants.colId}
        ) r ON i.${AppConstants.colId} = r.${AppConstants.colInvoiceId}
        LEFT JOIN ${AppConstants.ordersTable} o ON r.${AppConstants.colOrderId} = o.${AppConstants.colId}
        ORDER BY i.${AppConstants.colCreatedAt} DESC
        ''');

      return maps;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取发票(含订单信息)失败', e, stackTrace);
      rethrow;
    }
  }

  /// Get seller names with count, ordered by count (highest first)
  /// Returns a list of maps with 'seller_name' and 'count' keys
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() async {
    try {
      final List<Map<String, dynamic>> maps = await database.rawQuery(
        'SELECT ${AppConstants.colSellerName} as seller_name, COUNT(*) as count '
        'FROM ${AppConstants.invoicesTable} '
        'WHERE ${AppConstants.colSellerName} IS NOT NULL AND ${AppConstants.colSellerName} != "" '
        'GROUP BY ${AppConstants.colSellerName} '
        'ORDER BY count DESC, ${AppConstants.colSellerName} ASC',
      );

      return maps;
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleDb, '获取销售方名称统计失败', e, stackTrace);
      rethrow;
    }
  }
}
