import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_image_preview.dart';
import 'package:receipt_tamer/presentation/screens/orders/invoice_selector_screen.dart';

/// Order detail screen
class OrderDetailScreen extends ConsumerStatefulWidget {
  final int orderId;

  const OrderDetailScreen({super.key, required this.orderId});

  @override
  ConsumerState<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends ConsumerState<OrderDetailScreen> {
  Order? _order;
  final _generation = LedgerCoordinator.generation;
  bool _isLoading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  Future<void> _loadOrder() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      final order = await ref
          .read(orderRepositoryProvider)
          .getById(widget.orderId);
      if (mounted) {
        setState(() {
          _order = order;
          _isLoading = false;
          _loadError = order == null ? '订单不存在或已被删除' : null;
        });
      }
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
      if (mounted) {
        setState(() {
          _order = null;
          _isLoading = false;
          _loadError = '加载订单失败，请重试';
        });
      }
    }
  }

  Future<void> _handleEdit() async {
    final result = await context.push('/orders/${widget.orderId}/edit');
    if (result == true) {
      _loadOrder();
    }
  }

  Future<void> _handleDelete() async {
    final revision = LedgerCoordinator.revision;
    final selected = _order;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text(AppConstants.confirmDelete),
        content: const Text(AppConstants.confirmDeleteOrder),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(AppConstants.btnCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              AppConstants.btnDelete,
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final bool success;
      try {
        success = await LedgerCoordinator.run(
          () async {
            if (!mounted) return false;
            final current = await ref
                .read(orderRepositoryProvider)
                .getById(widget.orderId);
            if (current == null || current != selected) {
              throw const LedgerChanged();
            }
            if (!mounted) return false;
            return ref.read(orderProvider.notifier).deleteOrder(widget.orderId);
          },
          generation: _generation,
          revision: revision,
        );
      } on LedgerChanged catch (error) {
        if (mounted) AppNotice.warning(context, error.toString());
        return;
      } catch (_) {
        if (mounted) AppNotice.error(context, AppConstants.errorDeletingData);
        return;
      }
      if (mounted) {
        if (success) {
          logService.i(LogConfig.moduleUi, '订单已删除: id=${widget.orderId}');
          AppNotice.success(context, AppConstants.successDeleted);
          context.pop();
        } else {
          AppNotice.error(context, AppConstants.errorDeletingData);
        }
      }
    }
  }

  void _handleAddInvoice() {
    showGlassContentBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新增发票'),
              subtitle: const Text('创建一张新发票并关联'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final result = await context.push<bool>(
                  '/invoices/new?orderId=${widget.orderId}',
                );
                if (!mounted) return;
                if (result == true) {
                  _loadOrder();
                  // Invalidate the provider to refresh invoices list
                  ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.list_alt),
              title: const Text('选择已有发票'),
              subtitle: const Text('从已有发票中选择一张关联'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final result = await context.push<InvoiceSelectorResult>(
                  '/invoices/select?orderId=${widget.orderId}',
                );
                if (!mounted) return;
                if (result?.selectedInvoiceId != null) {
                  _loadOrder();
                  // Invalidate the provider to refresh invoices list
                  ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
                  AppNotice.success(context, '发票关联成功');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text(AppConstants.titleOrderDetail)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_order == null) {
      return Scaffold(
        appBar: AppBar(title: const Text(AppConstants.titleOrderDetail)),
        body: EmptyState(
          icon: Icons.receipt_long_outlined,
          title: _loadError ?? '订单不存在或已被删除',
          subtitle: '你可以重新加载，或返回订单列表刷新数据。',
          actionLabel: '重新加载',
          actionIcon: Icons.refresh,
          onAction: _loadOrder,
        ),
      );
    }

    final order = _order!;
    final invoices = ref.watch(invoicesByOrderIdProvider(order.id!));

    final orderDate = order.orderDate != null && order.orderDate!.isNotEmpty
        ? DateTime.tryParse(order.orderDate!)
        : null;
    final mealTime = DateFormatter.mealTimeFromString(order.mealTime);

    return Scaffold(
      appBar: AppBar(
        title: const Text(AppConstants.titleOrderDetail),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            onPressed: _handleEdit,
            tooltip: '编辑',
          ),
          IconButton(
            icon: const Icon(Icons.delete),
            onPressed: _handleDelete,
            tooltip: '删除',
          ),
        ],
      ),
      body: ScrollEdgeFog(
        showBottom: false,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image preview
              OrderImagePreview(imagePath: order.imagePath, height: 250),

              // Order details
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Amount card
                    _buildAmountCard(context, order, colorScheme),

                    const SizedBox(height: 16),

                    // Details card
                    _buildDetailsCard(
                      context,
                      order,
                      orderDate,
                      mealTime,
                      colorScheme,
                    ),

                    const SizedBox(height: 16),

                    // Invoices section
                    _buildInvoicesSection(
                      context,
                      order,
                      invoices,
                      colorScheme,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAmountCard(
    BuildContext context,
    Order order,
    ColorScheme colorScheme,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            colorScheme.primary.withValues(alpha: 0.1),
            colorScheme.primary.withValues(alpha: 0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        children: [
          Text(
            '实付款',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            DateFormatter.formatAmount(order.amount),
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailsCard(
    BuildContext context,
    Order order,
    DateTime? orderDate,
    MealTime? mealTime,
    ColorScheme colorScheme,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '订单信息',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            _buildDetailRow(
              '店铺名称',
              order.shopName.isEmpty ? '-' : order.shopName,
              Icons.store,
              colorScheme,
            ),
            const Divider(),
            _buildDetailRow(
              '订单号',
              order.orderNumber.isEmpty ? '-' : order.orderNumber,
              Icons.receipt,
              colorScheme,
            ),
            const Divider(),
            _buildDetailRow(
              '日期',
              orderDate != null ? DateFormatter.formatDisplay(orderDate) : '-',
              Icons.calendar_today,
              colorScheme,
            ),
            const Divider(),
            _buildDetailRow(
              '时段',
              DateFormatter.mealTimeToDisplayName(mealTime),
              Icons.access_time,
              colorScheme,
            ),
            const Divider(),
            _buildDetailRow(
              '录入时间',
              order.createdAt.isNotEmpty
                  ? DateFormatter.formatDisplayWithTime(
                      DateTime.tryParse(order.createdAt) ?? DateTime.now(),
                    )
                  : '-',
              Icons.edit_calendar,
              colorScheme,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String value,
    IconData icon,
    ColorScheme colorScheme,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInvoicesSection(
    BuildContext context,
    Order order,
    AsyncValue<List<dynamic>> invoices,
    ColorScheme colorScheme,
  ) {
    return invoices.when(
      data: (invoiceList) {
        final hasInvoice = invoiceList.isNotEmpty;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '关联发票',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _handleAddInvoice,
                      icon: Icon(
                        hasInvoice ? Icons.swap_horiz : Icons.add,
                        size: 18,
                      ),
                      label: Text(hasInvoice ? '关联其他发票' : '添加'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (invoiceList.isEmpty)
                  Center(
                    child: Column(
                      children: [
                        Icon(
                          Icons.description_outlined,
                          size: 48,
                          color: colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '暂无关联发票',
                          style: TextStyle(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  )
                else
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: invoiceList.length,
                    itemBuilder: (context, index) {
                      final invoice = invoiceList[index];
                      return ListTile(
                        leading: const Icon(Icons.description),
                        title: Text(
                          invoice.invoiceNumber.isEmpty
                              ? '未填写发票号'
                              : invoice.invoiceNumber,
                        ),
                        subtitle: Text(
                          DateFormatter.formatAmount(invoice.totalAmount),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          context.push('/invoices/${invoice.id}');
                        },
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
      loading: () => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '关联发票',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
      ),
      error: (error, stack) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '关联发票',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  '加载失败: $error',
                  style: TextStyle(color: colorScheme.error),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
