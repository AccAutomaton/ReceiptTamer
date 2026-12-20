import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart'
    show ReceiptPrefill;
import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/duplicate_warning_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_editor.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_file_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_history_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_recognition.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_recognition_review.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_image_preview.dart';

/// Order edit/add screen
class OrderEditScreen extends ConsumerStatefulWidget {
  final int? orderId; // If null, creating new order
  final String? initialImagePath; // Optional initial image path
  final bool fromAssistant;
  final ReceiptPrefill? prefill;
  final int remainingSharedCount; // Remaining shared files to process

  const OrderEditScreen({
    super.key,
    this.orderId,
    this.initialImagePath,
    this.fromAssistant = false,
    this.prefill,
    this.remainingSharedCount = 0,
  });

  @override
  ConsumerState<OrderEditScreen> createState() => _OrderEditScreenState();
}

class _OrderEditScreenState extends ConsumerState<OrderEditScreen> {
  final _formKey = GlobalKey<FormState>();
  final _shopNameController = TextEditingController();
  final _amountController = TextEditingController();
  final _amountFocus = FocusNode();
  bool _preparing = false;
  final _orderNumberController = TextEditingController();

  DateTime? _orderDate;
  MealTime? _mealTime;
  String? _imagePath;
  final FileService _fileService = FileService();
  final DuplicateDetectionService _duplicateDetectionService =
      DuplicateDetectionService();

  Order? _loadedOrder;
  final _generation = LedgerCoordinator.generation;
  bool _isLoading = false;
  bool _saveInProgress = false;
  bool _hasOcrResult = false; // 是否有 OCR 识别结果
  String? _loadError;
  int _loadRequest = 0;

  @override
  void initState() {
    super.initState();
    _imagePath = widget.initialImagePath;
    if (widget.orderId != null) {
      _loadOrder();
    } else {
      _prefill();
    }
  }

  void _prefill() {
    final fields = widget.prefill;
    if (fields == null) return;
    _shopNameController.text = fields.name;
    _orderNumberController.text = fields.number;
    _amountController.text = fields.amount;
    _orderDate = fields.date;
    _mealTime = fields.meal;
    _hasOcrResult = fields.needsReview;
  }

  @override
  void didUpdateWidget(OrderEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当导航到新的订单时（例如继续添加下一个），重置所有状态
    if (oldWidget.prefill != widget.prefill ||
        oldWidget.initialImagePath != widget.initialImagePath ||
        oldWidget.orderId != widget.orderId) {
      _resetState();
    }
  }

  void _resetState() {
    _formKey.currentState?.reset();
    // 清空输入框
    _shopNameController.clear();
    _amountController.clear();
    _orderNumberController.clear();

    // 重置状态
    setState(() {
      _loadRequest++;
      _loadError = null;
      _loadedOrder = null;
      _orderDate = null;
      _mealTime = null;
      _imagePath = widget.initialImagePath;
      _hasOcrResult = false;
    });

    // 如果是编辑模式，加载数据
    if (widget.orderId != null) {
      _loadOrder();
    } else {
      _prefill();
    }
  }

  @override
  void dispose() {
    _shopNameController.dispose();
    _amountFocus.dispose();
    _amountController.dispose();
    _orderNumberController.dispose();
    super.dispose();
  }

  Future<void> _loadOrder() async {
    final request = ++_loadRequest;
    final id = widget.orderId!;
    if (_loadError != null) setState(() => _loadError = null);
    try {
      final repository = ref.read(orderRepositoryProvider);
      final order = await repository.getById(id);
      if (!mounted || request != _loadRequest) return;
      if (order == null) {
        setState(() => _loadError = '订单不存在或已被删除');
        return;
      }
      setState(() {
        _loadedOrder = order;
        _shopNameController.text = order.shopName;
        _amountController.text = order.amount.toStringAsFixed(2);
        _orderNumberController.text = order.orderNumber;
        _imagePath = widget.initialImagePath ?? order.imagePath;
        if (order.orderDate != null && order.orderDate!.isNotEmpty) {
          _orderDate = DateTime.tryParse(order.orderDate!);
        }
        _mealTime = DateFormatter.mealTimeFromString(order.mealTime);
      });
    } catch (e, stackTrace) {
      if (!mounted || request != _loadRequest) return;
      logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
      setState(() => _loadError = '加载订单失败，请重试');
    }
  }

  Future<void> _pickImage() async {
    final request = _loadRequest;
    final file = await pickReceiptFile(context, invoice: false);
    if (!mounted || request != _loadRequest || file == null) return;
    setState(() {
      _imagePath = file.path;
    });
  }

  Future<void> _handleOCR() async {
    if (_preparing || _saveInProgress) return;
    final request = _loadRequest;
    setState(() => _preparing = true);
    try {
      if (_imagePath == null || _imagePath!.isEmpty) await _pickImage();
      final path = _imagePath;
      if (!mounted || path == null || path.isEmpty || request != _loadRequest) {
        return;
      }
      bool current() => request == _loadRequest && _imagePath == path;
      final ocrResult = await recognizeReceipt(
        context,
        ref,
        path: path,
        type: OcrType.order,
        manualFocus: _amountFocus,
        current: current,
      );
      if (!mounted || !current() || ocrResult == null) return;
      final suggestions = await reviewRecognition(
        context,
        ocrResult,
        amount: _amountController.text,
        date: _orderDate,
        meal: _mealTime,
        name: _shopNameController.text,
        number: _orderNumberController.text,
      );
      if (!mounted || !current() || suggestions == null) return;
      setState(() {
        _hasOcrResult = true;
        if (suggestions.amount case final value?) {
          _amountController.text = value;
        }
        if (suggestions.name case final value?) {
          _shopNameController.text = value;
        }
        if (suggestions.number case final value?) {
          _orderNumberController.text = value;
        }
        _orderDate = suggestions.date ?? _orderDate;
        _mealTime = suggestions.meal ?? _mealTime;
      });
      AppNotice.success(context, '识别完成');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _showShopNamePicker() async {
    final repository = ref.read(orderRepositoryProvider);
    final name = await showReceiptHistoryPicker(
      context,
      invoice: false,
      initialText: _shopNameController.text,
      load: () async => [
        for (final item in await repository.getShopNamesWithCount())
          (name: item['shop_name'] as String, count: item['count'] as int),
      ],
    );
    if (mounted && name != null) _shopNameController.text = name;
  }

  Future<void> _handleSave() async {
    if (_saveInProgress) return;
    _saveInProgress = true;
    try {
      if (!ReceiptEditor.validate(_formKey)) return;
      final amount = double.parse(_amountController.text);

      setState(() {
        _isLoading = true;
      });

      if (_imagePath != _loadedOrder?.imagePath &&
          !await ReceiptEditor.confirmSource(
            context,
            path: _imagePath!,
            pdf: false,
            choose: _pickImage,
          )) {
        return;
      }
      if (!mounted) return;
      final revision = LedgerCoordinator.revision;
      final duplicateReport = await _duplicateDetectionService.checkOrder(
        attachmentPath: _imagePath!,
        merchant: _shopNameController.text,
        orderNumber: _orderNumberController.text,
        orderDate: DateFormatter.formatStorage(_orderDate!),
        amount: amount,
        existingOrders: await ref.read(orderProvider.notifier).getAll(),
        existingInvoices: await ref.read(invoiceProvider.notifier).getAll(),
        excludeOrderId: widget.orderId,
      );
      if (!mounted) return;
      if (duplicateReport.hasMatches) {
        final shouldSave = await showDuplicateWarningDialog(
          context,
          report: duplicateReport,
          onOpenRecord: _openDuplicateRecord,
        );
        if (!shouldSave || !mounted) return;
      }

      final existingOrder = widget.orderId == null
          ? null
          : await ref.read(orderRepositoryProvider).getById(widget.orderId!);
      if (widget.orderId != null && existingOrder == null) {
        if (mounted) {
          AppNotice.error(context, '订单已不存在，请返回后刷新');
        }
        return;
      }

      final success = await LedgerCoordinator.run(
        () async {
          if (!mounted) return false;
          if (_loadedOrder != null && existingOrder != _loadedOrder) {
            throw const LedgerChanged();
          }
          // Keep file placement and its database reference together.
          final savedImagePath = await _fileService.saveReceiptAttachment(
            File(_imagePath!),
            isPdf: false,
            previousPath: existingOrder?.imagePath,
          );

          final orderDateStr = DateFormatter.formatStorage(_orderDate!);
          final mealTimeStr = _mealTime!.name;

          final order = widget.orderId != null
              ? Order(
                  id: widget.orderId,
                  imagePath: savedImagePath,
                  shopName: _shopNameController.text.trim(),
                  amount: amount,
                  orderDate: orderDateStr,
                  mealTime: mealTimeStr,
                  orderNumber: _orderNumberController.text.trim(),
                  createdAt: existingOrder!.createdAt,
                  updatedAt: DateTime.now().toIso8601String(),
                  hasInvoice: existingOrder.hasInvoice,
                )
              : Order.create(
                  imagePath: savedImagePath,
                  shopName: _shopNameController.text.trim(),
                  amount: amount,
                  orderDate: orderDateStr,
                  mealTime: mealTimeStr,
                  orderNumber: _orderNumberController.text.trim(),
                );

          return widget.orderId != null
              ? await ref.read(orderProvider.notifier).updateOrder(order)
              : await ref.read(orderProvider.notifier).createOrder(order);
        },
        generation: _generation,
        revision: revision,
      );

      if (mounted) {
        if (success) {
          logService.i(LogConfig.moduleUi, '订单保存成功');
          // Clean up temp file after successful save
          if (_imagePath != null) {
            _fileService.deleteTempFile(_imagePath!);
          }

          AppNotice.success(context, AppConstants.successSaved);

          // 队列和助手都只消耗本次实际保存的原件。换图后原件仍可继续处理。
          final original = widget.initialImagePath;
          if (context.canPop()) {
            context.pop(
              widget.orderId != null ||
                  original == null ||
                  _imagePath == original,
            );
          } else {
            context.go('/');
          }
        } else {
          AppNotice.error(context, AppConstants.errorSavingData);
        }
      }
    } on ReceiptFileUnavailable {
      if (mounted) AppNotice.error(context, '订单图片不存在或为空，请重新选择图片');
    } on LedgerChanged catch (error) {
      if (mounted) AppNotice.warning(context, error.toString());
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '保存订单失败', e, stackTrace);
      if (mounted) {
        AppNotice.error(context, AppConstants.errorSavingData);
      }
    } finally {
      _saveInProgress = false;
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _openDuplicateRecord(DuplicateRecordSnapshot record) {
    final id = record.id;
    if (id == null) return;
    final route = record.type == DuplicateRecordType.order
        ? '/orders/$id'
        : '/invoices/$id';
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.orderId != null;
    if (isEditing && _loadedOrder == null) {
      return ReceiptEditorPlaceholder(
        invoice: false,
        error: _loadError,
        onRetry: _loadOrder,
      );
    }
    final ocrState = ref.watch(ocrProvider);
    final loaded = _loadedOrder;
    final fields = isEditing ? null : widget.prefill;
    return ReceiptEditor(
      title: isEditing
          ? AppConstants.titleOrderEdit
          : AppConstants.titleOrderAdd,
      invoice: false,
      formKey: _formKey,
      originalText: {
        _amountController:
            loaded?.amount.toStringAsFixed(2) ?? fields?.amount ?? '',
        _shopNameController: loaded?.shopName ?? fields?.name ?? '',
        _orderNumberController: loaded?.orderNumber ?? fields?.number ?? '',
      },
      otherChanges:
          _imagePath != (loaded?.imagePath ?? widget.initialImagePath) ||
          _orderDate !=
              (DateTime.tryParse(loaded?.orderDate ?? '') ?? fields?.date) ||
          _mealTime !=
              (loaded == null
                  ? fields?.meal
                  : DateFormatter.mealTimeFromString(loaded.mealTime)),
      ocr: ocrState,
      review: _hasOcrResult,
      saving: _isLoading,
      onSave: _handleSave,
      onPick: _pickImage,
      preparing: _preparing,
      onRecognize: _handleOCR,
      original: _imagePath == null || _imagePath!.isEmpty
          ? null
          : OrderImagePreview(imagePath: _imagePath!, height: 212),
      fields: [
        AppAmountField(
          label: '实付金额',
          hint: '0.00',
          emphasized: true,
          controller: _amountController,
          focusNode: _amountFocus,
          required: true,
        ),
        AppDateField(
          label: AppConstants.labelOrderDate,
          initialValue: _orderDate,
          onChanged: (date) {
            setState(() {
              _orderDate = date;
            });
          },
          required: true,
        ),
        MealTimeField(
          value: _mealTime,
          onChanged: (value) => setState(() => _mealTime = value),
        ),
        ReceiptTextField(
          label: AppConstants.labelShopName,
          hint: AppConstants.hintShopName,
          controller: _shopNameController,
          icon: Icons.store,
          onHistory: _showShopNamePicker,
        ),
        ReceiptTextField(
          label: AppConstants.labelOrderNumber,
          hint: AppConstants.hintOrderNumber,
          controller: _orderNumberController,
          icon: Icons.receipt_long_outlined,
        ),
      ],
    );
  }
}
