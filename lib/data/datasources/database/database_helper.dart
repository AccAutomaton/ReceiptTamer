import 'dart:io';

import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/log_service.dart';
import '../../../core/services/log_config.dart';
import 'assistant_schema.dart';
import 'invoice_order_relation_table.dart';

/// Database helper class for managing SQLite database
class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static Database? _database;
  static Future<Database>? _openingDatabase;

  /// Get database instance
  Future<Database> get database async {
    final current = _database;
    if (current != null && current.isOpen) return current;

    final inFlight = _openingDatabase;
    if (inFlight != null) return inFlight;

    final opening = _initDatabase();
    _openingDatabase = opening;
    try {
      final opened = await opening;
      _database = opened;
      return opened;
    } finally {
      _openingDatabase = null;
    }
  }

  /// Initialize database
  Future<Database> _initDatabase() async {
    logService.i(LogConfig.moduleDb, '初始化数据库...');

    // Use FFI for Windows/Mac, regular sqflite for mobile
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      logService.i(LogConfig.moduleDb, '桌面平台使用 sqflite_ffi');
    }

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, AppConstants.databaseName);
    logService.i(LogConfig.moduleDb, '数据库路径: $path');

    return openLedger(path);
  }

  /// Open a live ledger. Backup files must be validated and rebuilt first.
  Future<Database> openLedger(String path) {
    return openDatabase(
      path,
      version: AppConstants.databaseVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: _onOpen,
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    logService.i(LogConfig.moduleDb, 'SQLite 外键约束已启用');
  }

  Future<void> _onOpen(Database db) async {
    final relationTable = InvoiceOrderRelationTable(database: db);
    await relationTable.deleteOrphanedRelations();
    await relationTable.enforceSingleInvoicePerOrder();
    await AssistantSchema.install(db);
  }

  /// Create tables when database is first created
  Future<void> _onCreate(Database db, int version) async {
    logService.i(LogConfig.moduleDb, '创建数据库表，版本: $version');
    await createBusinessSchema(db);
    await AssistantSchema.install(db);
  }

  /// Shared by new ledgers and portable copies. No local history or triggers.
  static Future<void> createBusinessSchema(DatabaseExecutor db) async {
    // Create orders table
    await db.execute('''
      CREATE TABLE ${AppConstants.ordersTable} (
        ${AppConstants.colId} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${AppConstants.colImagePath} TEXT NOT NULL,
        ${AppConstants.colShopName} TEXT,
        ${AppConstants.colAmount} REAL,
        ${AppConstants.colOrderDate} TEXT,
        ${AppConstants.colMealTime} TEXT,
        ${AppConstants.colOrderNumber} TEXT,
        ${AppConstants.colCreatedAt} TEXT NOT NULL,
        ${AppConstants.colUpdatedAt} TEXT NOT NULL
      )
    ''');
    logService.i(LogConfig.moduleDb, '已创建 ${AppConstants.ordersTable} 表');

    // Create invoices table
    await db.execute('''
      CREATE TABLE ${AppConstants.invoicesTable} (
        ${AppConstants.colId} INTEGER PRIMARY KEY AUTOINCREMENT,
        ${AppConstants.colImagePath} TEXT NOT NULL,
        ${AppConstants.colInvoiceNumber} TEXT,
        ${AppConstants.colInvoiceDate} TEXT,
        ${AppConstants.colTotalAmount} REAL,
        ${AppConstants.colSellerName} TEXT DEFAULT '',
        ${AppConstants.colCreatedAt} TEXT NOT NULL,
        ${AppConstants.colUpdatedAt} TEXT NOT NULL
      )
    ''');
    logService.i(LogConfig.moduleDb, '已创建 ${AppConstants.invoicesTable} 表');

    // Create invoice_order_relations table
    await db.execute('''
      CREATE TABLE ${AppConstants.invoiceOrderRelationsTable} (
        ${AppConstants.colInvoiceId} INTEGER NOT NULL,
        ${AppConstants.colOrderId} INTEGER NOT NULL,
        PRIMARY KEY (${AppConstants.colInvoiceId}, ${AppConstants.colOrderId}),
        FOREIGN KEY (${AppConstants.colInvoiceId}) REFERENCES ${AppConstants.invoicesTable}(${AppConstants.colId}) ON DELETE CASCADE,
        FOREIGN KEY (${AppConstants.colOrderId}) REFERENCES ${AppConstants.ordersTable}(${AppConstants.colId}) ON DELETE CASCADE
      )
    ''');
    logService.i(
      LogConfig.moduleDb,
      '已创建 ${AppConstants.invoiceOrderRelationsTable} 表',
    );

    // Create indexes for better query performance
    await db.execute('''
      CREATE INDEX idx_orders_created_at ON ${AppConstants.ordersTable}(${AppConstants.colCreatedAt} DESC)
    ''');

    await db.execute('''
      CREATE INDEX idx_invoices_created_at ON ${AppConstants.invoicesTable}(${AppConstants.colCreatedAt} DESC)
    ''');

    await db.execute('''
      CREATE INDEX idx_invoice_order_relations_invoice_id
      ON ${AppConstants.invoiceOrderRelationsTable}(${AppConstants.colInvoiceId})
    ''');

    await db.execute('''
      CREATE UNIQUE INDEX ${InvoiceOrderRelationTable.orderIdUniqueIndexName}
      ON ${AppConstants.invoiceOrderRelationsTable}(${AppConstants.colOrderId})
    ''');
  }

  /// Upgrade database when version changes
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    logService.i(LogConfig.moduleDb, '数据库升级，从版本 $oldVersion 到 $newVersion');
    if (oldVersion < 2) {
      final relationTable = InvoiceOrderRelationTable(database: db);
      await relationTable.deleteOrphanedRelations();
      final removedCount = await relationTable.enforceSingleInvoicePerOrder();
      logService.i(LogConfig.moduleDb, '数据库版本 2 迁移完成，清理重复关联 $removedCount 条');
    }
    if (oldVersion < 3) await AssistantSchema.install(db);
  }

  /// Close database connection
  Future<void> close() async {
    logService.i(LogConfig.moduleDb, '关闭数据库连接');
    final db = await database;
    await db.close();
    _database = null;
    _openingDatabase = null;
    logService.i(LogConfig.moduleDb, '数据库连接已关闭');
  }

  /// Get database file size
  Future<int> getDatabaseSize() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, AppConstants.databaseName);
    final file = File(path);
    if (await file.exists()) {
      return await file.length();
    }
    return 0;
  }

  /// Get database file path
  Future<String> getDatabasePath() async {
    final dbPath = await getDatabasesPath();
    return join(dbPath, AppConstants.databaseName);
  }
}
