import 'package:sqflite/sqflite.dart';

import '../../core/models/ledger_month_summary.dart';
import '../datasources/database/database_helper.dart';
import '../datasources/database/invoice_table.dart';
import '../datasources/database/invoice_order_relation_table.dart';
import '../models/invoice.dart';
import '../services/ledger_coordinator.dart';
import '../services/receipt_media.dart';

/// Invoice repository
/// Provides data access methods for invoices using the invoice table
/// Order relationships are managed through InvoiceOrderRelationTable
class InvoiceRepository {
  InvoiceRepository({Database? database})
    : _databaseOverride = database,
      _dbHelper = DatabaseHelper();

  final DatabaseHelper _dbHelper;
  final Database? _databaseOverride;

  Future<Database> get _database async =>
      _databaseOverride ?? await _dbHelper.database;

  Future<T> _withInvoices<T>(Future<T> Function(InvoiceTable) action) =>
      LedgerCoordinator.run(
        () async => action(InvoiceTable(database: await _database)),
      );

  Future<T> _withRelations<T>(
    Future<T> Function(InvoiceOrderRelationTable) action,
  ) => LedgerCoordinator.run(
    () async => action(InvoiceOrderRelationTable(database: await _database)),
  );

  /// Create a new invoice with optional order relations
  /// Note: When associating orders with this invoice, any existing relations
  /// between these orders and other invoices will be removed first.
  /// This ensures one order can only be associated with one invoice at a time.
  Future<int> create(Invoice invoice, {List<int>? orderIds}) =>
      LedgerCoordinator.write(() async {
        final db = await _database;
        return db.transaction((transaction) async {
          final id = await InvoiceTable(database: transaction).insert(invoice);

          if (orderIds != null) {
            await InvoiceOrderRelationTable(
              database: transaction,
            ).replaceRelationsForInvoice(id, orderIds);
          }

          return id;
        });
      });

  /// Update an existing invoice and its order relations
  /// Note: When associating orders with this invoice, any existing relations
  /// between these orders and other invoices will be removed first.
  /// This ensures one order can only be associated with one invoice at a time.
  Future<int> update(Invoice invoice, {List<int>? orderIds}) =>
      LedgerCoordinator.write(() async {
        final db = await _database;
        return ReceiptMedia.change(db, 'invoices', invoice.id, (
          transaction,
        ) async {
          final count = await InvoiceTable(database: transaction).update(
            invoice.copyWith(updatedAt: DateTime.now().toIso8601String()),
          );

          if (count > 0 && orderIds != null && invoice.id != null) {
            await InvoiceOrderRelationTable(
              database: transaction,
            ).replaceRelationsForInvoice(invoice.id!, orderIds);
          }

          return count;
        }, replacement: invoice.imagePath);
      });

  /// Delete an invoice by ID
  /// Note: Relations will be deleted automatically by CASCADE,
  /// but linked orders will NOT be deleted - they remain independent.
  Future<int> delete(int id) => LedgerCoordinator.write(() async {
    final db = await _database;
    return ReceiptMedia.change(db, 'invoices', id, (transaction) async {
      final count = await InvoiceTable(database: transaction).delete(id);
      if (count > 0) {
        await InvoiceOrderRelationTable(
          database: transaction,
        ).deleteByInvoiceId(id);
      }
      return count;
    });
  });

  Future<int> deleteAll() => LedgerCoordinator.write(
    () async => ReceiptMedia.change(
      await _database,
      'invoices',
      null,
      (tx) => InvoiceTable(database: tx).deleteAll(),
      all: true,
    ),
  );

  /// Get an invoice by ID
  Future<Invoice?> getById(int id) =>
      _withInvoices((table) => table.getById(id));

  Future<List<Invoice>> getByIds(List<int> ids) =>
      _withInvoices((table) => table.getByIds(ids));

  /// Get all invoices
  Future<List<Invoice>> getAll({int? limit, int? offset}) =>
      _withInvoices((table) => table.getAll(limit: limit, offset: offset));

  /// Get the latest invoices by collection time for the home archive.
  Future<List<Invoice>> getRecentlyCreated({int limit = 10}) =>
      _withInvoices((table) => table.getRecentlyCreated(limit: limit));

  /// Read-only month index used by the virtualized ledger and fast scroller.
  Future<List<LedgerMonthSummary>> getMonthSummaries() =>
      _withInvoices((table) => table.getMonthSummaries());

  /// Get invoices by order ID
  Future<List<Invoice>> getByOrderId(int orderId, {int? limit, int? offset}) =>
      _withInvoices(
        (table) => table.getByOrderId(orderId, limit: limit, offset: offset),
      );

  /// Get invoices by invoice number (exact match)
  Future<List<Invoice>> getByInvoiceNumber(String invoiceNumber) =>
      _withInvoices((table) => table.getByInvoiceNumber(invoiceNumber));

  /// Get invoices by invoice number (partial match)
  Future<List<Invoice>> searchByInvoiceNumber(String invoiceNumber) =>
      _withInvoices((table) => table.searchByInvoiceNumber(invoiceNumber));

  /// Get invoices by date range
  Future<List<Invoice>> getByDateRange(DateTime start, DateTime end) =>
      _withInvoices((table) => table.getByDateRange(start, end));

  /// Get invoices created today
  Future<List<Invoice>> getTodayInvoices() =>
      _withInvoices((table) => table.getTodayInvoices());

  /// Get invoices created this month
  Future<List<Invoice>> getThisMonthInvoices() =>
      _withInvoices((table) => table.getThisMonthInvoices());

  /// Get invoices without linked orders
  Future<List<Invoice>> getWithoutOrders() =>
      _withInvoices((table) => table.getWithoutOrders());

  /// Get the total amount of all invoices
  Future<double> getTotalAmount() =>
      _withInvoices((table) => table.getTotalAmount());

  /// Get the total amount for a date range
  Future<double> getTotalAmountByDateRange(DateTime start, DateTime end) =>
      _withInvoices((table) => table.getTotalAmountByDateRange(start, end));

  /// Get invoice count
  Future<int> getCount() => _withInvoices((table) => table.getCount());

  /// Get invoice count by order ID
  Future<int> getCountByOrderId(int orderId) =>
      _withInvoices((table) => table.getCountByOrderId(orderId));

  /// Search invoices by multiple criteria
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
  }) => _withInvoices(
    (table) => table.search(
      keyword: keyword,
      invoiceNumber: invoiceNumber,
      sellerName: sellerName,
      orderId: orderId,
      minAmount: minAmount,
      maxAmount: maxAmount,
      startDate: startDate,
      endDate: endDate,
      hasLinkedOrder: hasLinkedOrder,
      limit: limit,
      offset: offset,
    ),
  );

  /// Get invoices with their related order information (JOIN query)
  Future<List<Map<String, dynamic>>> getWithOrderInfo() =>
      _withInvoices((table) => table.getWithOrderInfo());

  /// Get order IDs for an invoice
  Future<List<int>> getOrderIdsForInvoice(int invoiceId) =>
      _withRelations((table) => table.getOrderIdsForInvoice(invoiceId));

  Future<Map<int, Set<int>>> getOrderIdsForInvoices(List<int> invoiceIds) =>
      _withRelations((table) => table.getOrderIdsForInvoices(invoiceIds));

  /// Get order count for an invoice
  Future<int> getOrderCountForInvoice(int invoiceId) =>
      _withRelations((table) => table.getOrderCountForInvoice(invoiceId));

  /// Get order counts for multiple invoices
  Future<Map<int, int>> getOrderCountsForInvoices(List<int> invoiceIds) =>
      _withRelations((table) => table.getOrderCountsForInvoices(invoiceIds));

  /// Update order relations for an invoice
  /// Note: This will remove any existing relations the orders have with other invoices.
  /// This ensures one order can only be associated with one invoice at a time.
  Future<void> updateOrderRelations(int invoiceId, List<int> orderIds) =>
      LedgerCoordinator.run(() async {
        await InvoiceOrderRelationTable(
          database: await _database,
        ).replaceRelationsForInvoice(invoiceId, orderIds);
        LedgerCoordinator.didChange();
      }, generation: LedgerCoordinator.generation);

  /// Get seller names with count, ordered by count (highest first)
  /// Returns a list of maps with 'seller_name' and 'count' keys
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() =>
      _withInvoices((table) => table.getSellerNamesWithCount());

  /// Close database connection
  Future<void> close() => LedgerCoordinator.run(_dbHelper.close);
}
