import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/image_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/utils/ai_use_disclosure.dart';
import 'package:receipt_tamer/presentation/utils/share_import_actions.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/duplicate_warning_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_editor.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_history_picker.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_image_preview.dart';

/// Order edit/add screen
class OrderEditScreen extends ConsumerStatefulWidget {
  final int? orderId; // If null, creating new order
  final String? initialImagePath; // Optional initial image path
  final bool fromAssistant;
  final int remainingSharedCount; // Remaining shared files to process

  const OrderEditScreen({
    super.key,
    this.orderId,
    this.initialImagePath,
    this.fromAssistant = false,
    this.remainingSharedCount = 0,
  });

  @override
  ConsumerState<OrderEditScreen> createState() => _OrderEditScreenState();
}

class _OrderEditScreenState extends ConsumerState<OrderEditScreen> {
  final _formKey = GlobalKey<FormState>();
  final _shopNameController = TextEditingController();
  final _amountController = TextEditingController();
  final _orderNumberController = TextEditingController();

  DateTime? _orderDate;
  MealTime? _mealTime;
  String? _imagePath;
  final ImageService _imageService = ImageService();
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
    }
  }

  @override
  void didUpdateWidget(OrderEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当导航到新的订单时（例如继续添加下一个），重置所有状态
    if (oldWidget.initialImagePath != widget.initialImagePath ||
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
    }
  }

  @override
  void dispose() {
    _shopNameController.dispose();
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
        _imagePath = order.imagePath;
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
    FocusManager.instance.primaryFocus?.unfocus();
    ImageSource? source;
    try {
      source = await showGlassContentBottomSheet<ImageSource>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HyperPreference(
                  leading: const HyperIcon(Icons.camera_alt),
                  title: const Text(AppConstants.btnTakePhoto),
                  onTap: () => Navigator.pop(context, ImageSource.camera),
                ),
                HyperPreference(
                  leading: const HyperIcon(Icons.photo_library),
                  title: const Text(AppConstants.btnSelectFromGallery),
                  onTap: () => Navigator.pop(context, ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );

      if (!mounted || source == null) return;
      final imageFile = source == ImageSource.camera
          ? await _imageService.pickImageFromCamera()
          : await _imageService.pickImageFromGallery();

      if (imageFile != null && mounted) {
        setState(() {
          _imagePath = imageFile.path;
        });
      }
    } on PlatformException catch (e) {
      logService.e(
        LogConfig.moduleUi,
        '选择订单图片失败',
        e.runtimeType,
        StackTrace.current,
      );
      if (mounted) {
        final isCamera = source == ImageSource.camera;
        final isPermissionError =
            e.code.contains('denied') ||
            e.code.contains('restricted') ||
            e.code.contains('permission');
        AppNotice.error(
          context,
          isPermissionError
              ? isCamera
                    ? '无法访问相机，请在系统设置中允许相机权限'
                    : '无法访问相册，请在系统设置中允许照片权限'
              : '选择图片失败，请重试',
        );
      }
    } catch (e) {
      logService.e(
        LogConfig.moduleUi,
        '选择订单图片失败',
        e.runtimeType,
        StackTrace.current,
      );
      if (mounted) {
        AppNotice.error(context, '选择图片失败，请重试');
      }
    }
  }

  Future<void> _handleOCR() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final imagePath = _imagePath;
    if (imagePath == null || imagePath.isEmpty) {
      AppNotice.warning(context, '请先选择图片');
      return;
    }

    logService.i(LogConfig.moduleUi, '开始订单 OCR 识别');

    final backendConfig = await _ensureAiBackendConfigured();
    if (backendConfig == null || !mounted) return;

    final uploadAllowed = await confirmCloudUploadIfNeeded(
      context,
      config: backendConfig,
      content: backendConfig.cloud.isMultimodal
          ? CloudUploadContent.orderImage
          : CloudUploadContent.orderText,
    );
    if (!uploadAllowed || !mounted || _imagePath != imagePath) return;

    // Show progress dialog
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: _OcrProgressDialog(
            imagePath: imagePath,
            approvedConfig: backendConfig,
            onResult: (ocrResult) {
              if (ocrResult?.success == true) {
                setState(() {
                  _hasOcrResult = true;
                  if (ocrResult?.shopName != null &&
                      ocrResult!.shopName!.isNotEmpty) {
                    _shopNameController.text = ocrResult.shopName!;
                  }
                  if (ocrResult?.amount != null && ocrResult!.amount! > 0) {
                    _amountController.text = ocrResult.amount!.toStringAsFixed(
                      2,
                    );
                  }
                  if (ocrResult?.orderNumber != null &&
                      ocrResult!.orderNumber!.isNotEmpty) {
                    _orderNumberController.text = ocrResult.orderNumber!;
                  }
                  // Parse orderTime from OCR result into orderDate and mealTime
                  if (ocrResult?.orderTime != null &&
                      ocrResult!.orderTime!.isNotEmpty) {
                    final (
                      dateStr,
                      mealTime,
                    ) = DateFormatter.parseDateTimeToOrderDateAndMealTime(
                      ocrResult.orderTime,
                    );
                    if (dateStr != null) {
                      _orderDate = DateTime.tryParse(dateStr);
                    }
                    _mealTime = mealTime;
                  }
                });
                logService.i(LogConfig.moduleUi, '订单 OCR 识别成功');
                AppNotice.success(context, 'OCR 识别成功');
              } else {
                AppNotice.error(context, ocrResult?.errorMessage ?? 'OCR 识别失败');
              }
            },
          ),
        ),
      );
    }
  }

  Future<LlmBackendConfig?> _ensureAiBackendConfigured() async {
    final config = await LlmConfigService().load();
    if (config.backendType != LlmBackendType.unset) return config;
    if (!mounted) return null;

    final choice = await showAiAnalysisChoiceDialog(context);
    if (!mounted || choice == null) return null;
    if (choice == AiAnalysisChoice.manual) {
      if (mounted) {
        AppNotice.info(context, '已选择手工录入，可直接填写并保存');
      }
      return null;
    }

    await context.push(
      choice == AiAnalysisChoice.cloud
          ? '/settings/model-management?section=provider'
          : '/settings/model-management',
    );
    if (!mounted) return null;
    final updatedConfig = await LlmConfigService().load();
    return updatedConfig.backendType == LlmBackendType.unset
        ? null
        : updatedConfig;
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

  void _showContinueDialog() {
    final service = ShareHandlerService();
    final items = service.pendingSharedMedia
        ?.where((item) => item.isImage)
        .toList(growable: false);

    if (items == null || items.isEmpty) {
      context.go(service.hasPendingSharedMedia ? '/share' : '/');
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('继续添加'),
        content: Text('还有 ${items.length} 个待处理的图片。\n\n是否继续添加下一个订单？'),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () async {
              Navigator.pop(dialogContext);
              final abandon = await confirmAbandonSharedImport(
                context,
                pendingCount:
                    service.pendingSharedMedia?.length ?? items.length,
              );
              if (!abandon || !mounted) return;
              service.clearPendingSharedMedia();
              context.go('/');
            },
            child: const Text('放弃全部'),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () {
              Navigator.pop(dialogContext);
              context.go('/');
            },
            child: const Text('稍后处理'),
          ),
          HyperAction(
            onPressed: () {
              Navigator.pop(dialogContext);
              // 获取下一个待处理的图片
              final nextItem = items.first;
              final remainingItems = items.skip(1).toList();

              // 导航到下一个订单编辑页面
              context.go(
                '/orders/new?sharedPath=${Uri.encodeComponent(nextItem.path)}&remainingCount=${remainingItems.length}',
              );
            },
            child: const Text('继续添加'),
          ),
        ],
      ),
    );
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

          // 助手草稿和系统分享队列相互独立。
          final isFromShare =
              !widget.fromAssistant && widget.initialImagePath != null;

          if (isFromShare) {
            final shareService = ShareHandlerService();
            shareService.completePendingSharedMedia(widget.initialImagePath!);
            final hasMoreImages =
                shareService.pendingSharedMedia?.any((item) => item.isImage) ==
                true;
            if (hasMoreImages) {
              // 还有待处理的图片，显示继续对话框
              _showContinueDialog();
            } else if (shareService.hasPendingSharedMedia) {
              // 仍有 PDF 等非订单附件，回到类型选择页继续处理。
              context.go('/share');
            } else {
              // 已完成全部分享导入。
              context.go('/');
            }
          } else {
            // 用户在表单中换图时，助手保留原附件。
            context.pop(
              !widget.fromAssistant || _imagePath == widget.initialImagePath,
            );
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
    return ReceiptEditor(
      title: isEditing
          ? AppConstants.titleOrderEdit
          : AppConstants.titleOrderAdd,
      invoice: false,
      formKey: _formKey,
      originalText: {
        _amountController: loaded?.amount.toStringAsFixed(2) ?? '',
        _shopNameController: loaded?.shopName ?? '',
        _orderNumberController: loaded?.orderNumber ?? '',
      },
      otherChanges:
          _imagePath != (loaded?.imagePath ?? widget.initialImagePath) ||
          _orderDate != DateTime.tryParse(loaded?.orderDate ?? '') ||
          _mealTime !=
              (loaded == null
                  ? null
                  : DateFormatter.mealTimeFromString(loaded.mealTime)),
      ocr: ocrState,
      review: _hasOcrResult,
      saving: _isLoading,
      onSave: _handleSave,
      onPick: _pickImage,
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

class _OcrProgressDialog extends ConsumerStatefulWidget {
  final String imagePath;
  final LlmBackendConfig approvedConfig;
  final void Function(OcrResult?) onResult;

  const _OcrProgressDialog({
    required this.imagePath,
    required this.approvedConfig,
    required this.onResult,
  });

  @override
  ConsumerState<_OcrProgressDialog> createState() => _OcrProgressDialogState();
}

class _OcrProgressDialogState extends ConsumerState<_OcrProgressDialog> {
  bool _started = false;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    // Start OCR after the dialog is built
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startOcr();
    });
  }

  Future<void> _startOcr() async {
    if (_started) return;
    _started = true;

    final result = await ref
        .read(ocrProvider.notifier)
        .recognizeOrderWithProgress(
          widget.imagePath,
          approvedConfig: widget.approvedConfig,
        );

    if (_cancelled) {
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }

    if (mounted) {
      Navigator.of(context).pop();
      widget.onResult(result);
    }
  }

  void _handleCancel() {
    if (_cancelled) return;
    setState(() {
      _cancelled = true;
    });
    ref.read(ocrProvider.notifier).cancelRecognition();
  }

  @override
  Widget build(BuildContext context) => ReceiptRecognitionStatus(
    ocr: ref.watch(ocrProvider),
    cancelled: _cancelled,
    onCancel: _handleCancel,
  );
}
