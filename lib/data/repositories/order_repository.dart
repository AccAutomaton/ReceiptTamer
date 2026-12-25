import 'package:sqflite/sqflite.dart';

import '../../core/models/ledger_month_summary.dart';
import '../datasources/database/database_helper.dart';
import '../datasources/database/invoice_order_relation_table.dart';
import '../datasources/database/order_table.dart';
import '../services/ledger_coordinator.dart';
import '../services/receipt_media.dart';
import '../models/order.dart';
import '../models/uninvoiced_shop_summary.dart';

/// Order repository
/// Provides data access methods for orders using the order table
class OrderRepository {
  OrderRepository({Database? database})
    : _databaseOverride = database,
      _dbHelper = DatabaseHelper();

  final DatabaseHelper _dbHelper;
  final Database? _databaseOverride;

  Future<Database> get _database async =>
      _databaseOverride ?? await _dbHelper.database;

  Future<T> _withOrders<T>(Future<T> Function(OrderTable) action) =>
      LedgerCoordinator.run(
        () async => action(OrderTable(database: await _database)),
      );

  Future<T> _withRelations<T>(
    Future<T> Function(InvoiceOrderRelationTable) action,
  ) => LedgerCoordinator.run(
    () async => action(InvoiceOrderRelationTable(database: await _database)),
  );

  Future<int> create(Order order) => LedgerCoordinator.write(
    () async => OrderTable(database: await _database).insert(order),
  );

  Future<int> update(Order order) => LedgerCoordinator.write(() async {
    final db = await _database;
    return ReceiptMedia.change(
      db,
      'orders',
      order.id,
      (tx) => OrderTable(
        database: tx,
      ).update(order.copyWith(updatedAt: DateTime.now().toIso8601String())),
      replacement: order.imagePath,
    );
  });

  Future<int> delete(int id) => LedgerCoordinator.write(() async {
    final db = await _database;
    return ReceiptMedia.change(db, 'orders', id, (transaction) async {
      final count = await OrderTable(database: transaction).delete(id);
      if (count > 0) {
        await InvoiceOrderRelationTable(
          database: transaction,
        ).deleteByOrderId(id);
      }
      return count;
    });
  });

  Future<int> deleteAll() => LedgerCoordinator.write(
    () async => ReceiptMedia.change(
      await _database,
      'orders',
      null,
      (tx) => OrderTable(database: tx).deleteAll(),
      all: true,
    ),
  );

  /// Get an order by ID
  Future<Order?> getById(int id) => _withOrders((table) => table.getById(id));

  /// Batch-read orders by ID for relation closure checks.
  Future<List<Order>> getByIds(List<int> ids) =>
      _withOrders((table) => table.getByIds(ids));

  /// Get all orders
  Future<List<Order>> getAll({int? limit, int? offset}) =>
      _withOrders((table) => table.getAll(limit: limit, offset: offset));

  /// Get the latest orders by collection time for the home archive.
  Future<List<Order>> getRecentlyCreated({int limit = 10}) =>
      _withOrders((table) => table.getRecentlyCreated(limit: limit));

  /// Read-only month index used by the virtualized ledger and fast scroller.
  Future<List<LedgerMonthSummary>> getMonthSummaries() =>
      _withOrders((table) => table.getMonthSummaries());

  /// Get orders by shop name (partial match)
  Future<List<Order>> getByShopName(String shopName) =>
      _withOrders((table) => table.getByShopName(shopName));

  /// Get orders by order number (exact match)
  Future<List<Order>> getByOrderNumber(String orderNumber) =>
      _withOrders((table) => table.getByOrderNumber(orderNumber));

  /// Get orders by date range
  Future<List<Order>> getByDateRange(DateTime start, DateTime end) =>
      _withOrders((table) => table.getByDateRange(start, end));

  /// Get orders created today
  Future<List<Order>> getTodayOrders() =>
      _withOrders((table) => table.getTodayOrders());

  /// Get orders created this month
  Future<List<Order>> getThisMonthOrders() =>
      _withOrders((table) => table.getThisMonthOrders());

  /// Get the total amount of all orders
  Future<double> getTotalAmount() =>
      _withOrders((table) => table.getTotalAmount());

  /// Get the total amount for a date range
  Future<double> getTotalAmountByDateRange(DateTime start, DateTime end) =>
      _withOrders((table) => table.getTotalAmountByDateRange(start, end));

  /// Get order count
  Future<int> getCount() => _withOrders((table) => table.getCount());

  /// Get orders without linked invoices
  Future<List<Order>> getWithoutInvoices() =>
      _withOrders((table) => table.getWithoutInvoices());

  /// Get uninvoiced order summaries grouped by shop.
  Future<List<UninvoicedShopSummary>> getUninvoicedShopSummaries({
    DateTime? startDate,
    DateTime? endDate,
  }) => _withOrders(
    (table) => table.getUninvoicedShopSummaries(
      startDate: startDate,
      endDate: endDate,
    ),
  );

  /// Get uninvoiced order details for a shop.
  Future<List<Order>> getUninvoicedOrdersForShop(
    String shopKey, {
    DateTime? startDate,
    DateTime? endDate,
  }) => _withOrders(
    (table) => table.getUninvoicedOrdersForShop(
      shopKey,
      startDate: startDate,
      endDate: endDate,
    ),
  );

  /// Search orders by multiple criteria
  /// [hasLinkedInvoice] - null: all orders, true: only orders with invoices, false: only orders without invoices
  Future<List<Order>> search({
    String? shopName,
    String? orderNumber,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasLinkedInvoice,
    int? limit,
    int? offset,
  }) => _withOrders(
    (table) => table.search(
      shopName: shopName,
      orderNumber: orderNumber,
      minAmount: minAmount,
      maxAmount: maxAmount,
      startDate: startDate,
      endDate: endDate,
      hasLinkedInvoice: hasLinkedInvoice,
      limit: limit,
      offset: offset,
    ),
  );

  /// Search orders with invoice relation filter
  /// [hasInvoice] - null: all orders, true: only orders with invoices, false: only orders without invoices
  /// [excludeInvoiceId] - exclude orders already linked to this invoice (for editing)
  Future<List<Order>> searchWithInvoiceRelation({
    String? keyword,
    double? minAmount,
    double? maxAmount,
    DateTime? startDate,
    DateTime? endDate,
    bool? hasInvoice,
    int? excludeInvoiceId,
  }) => _withOrders(
    (table) => table.searchWithInvoiceRelation(
      keyword: keyword,
      minAmount: minAmount,
      maxAmount: maxAmount,
      startDate: startDate,
      endDate: endDate,
      hasInvoice: hasInvoice,
      excludeInvoiceId: excludeInvoiceId,
    ),
  );

  /// Get orders with their invoice relation info
  /// [excludeInvoiceId] - exclude orders already linked to this invoice (for editing)
  Future<List<Map<String, dynamic>>> getOrdersWithInvoiceInfo({
    int? excludeInvoiceId,
  }) => _withOrders(
    (table) =>
        table.getOrdersWithInvoiceInfo(excludeInvoiceId: excludeInvoiceId),
  );

  /// Get invoice IDs linked to a specific order
  Future<List<int>> getInvoiceIdsForOrder(int orderId) =>
      _withOrders((table) => table.getInvoiceIdsForOrder(orderId));

  Future<Map<int, Set<int>>> getInvoiceIdsForOrders(List<int> orderIds) =>
      _withRelations((table) => table.getInvoiceIdsForOrders(orderIds));

  /// Get invoice counts for multiple orders in one database round trip.
  Future<Map<int, int>> getInvoiceCountsForOrders(List<int> orderIds) =>
      _withRelations((table) => table.getInvoiceCountsForOrders(orderIds));

  /// Get shop names with count, ordered by count (highest first)
  /// Returns a list of maps with 'shop_name' and 'count' keys
  Future<List<Map<String, dynamic>>> getShopNamesWithCount() =>
      _withOrders((table) => table.getShopNamesWithCount());

  /// Close database connection
  Future<void> close() => LedgerCoordinator.run(_dbHelper.close);
}
