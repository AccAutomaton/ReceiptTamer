import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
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
import 'package:receipt_tamer/presentation/screens/invoices/order_selector_screen.dart';
import 'package:receipt_tamer/presentation/utils/ai_use_disclosure.dart';
import 'package:receipt_tamer/presentation/utils/share_import_actions.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/duplicate_warning_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_editor.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_history_picker.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/relation_transfer_dialog.dart';

/// Invoice edit/add screen
class InvoiceEditScreen extends ConsumerStatefulWidget {
  final int? invoiceId; // If null, creating new invoice
  final int? initialOrderId; // Optional initial order ID
  final List<int> initialOrderIds; // Optional initial order IDs
  final String? initialFilePath; // Optional initial file path (image or PDF)
  final bool fromAssistant;
  final int remainingSharedCount; // Remaining shared files to process

  const InvoiceEditScreen({
    super.key,
    this.invoiceId,
    this.initialOrderId,
    this.initialOrderIds = const [],
    this.initialFilePath,
    this.fromAssistant = false,
    this.remainingSharedCount = 0,
  });

  List<int> get effectiveInitialOrderIds {
    final ids = <int>[];
    for (final orderId in initialOrderIds) {
      if (!ids.contains(orderId)) ids.add(orderId);
    }
    if (initialOrderId != null && !ids.contains(initialOrderId)) {
      ids.add(initialOrderId!);
    }
    return ids;
  }

  @override
  ConsumerState<InvoiceEditScreen> createState() => _InvoiceEditScreenState();
}

class _InvoiceEditScreenState extends ConsumerState<InvoiceEditScreen> {
  final _formKey = GlobalKey<FormState>();
  final _invoiceNumberController = TextEditingController();
  final _amountController = TextEditingController();
  final _sellerNameController = TextEditingController();

  DateTime? _invoiceDate;
  List<int> _selectedOrderIds = [];
  final Set<int> _approvedTransferOrderIds = {};
  String? _filePath;
  bool _isPdf = false;
  final ImageService _imageService = ImageService();
  final FileService _fileService = FileService();
  final DuplicateDetectionService _duplicateDetectionService =
      DuplicateDetectionService();

  Invoice? _loadedInvoice;
  Set<int> _initialOrderIds = {};
  int? _approvalRevision;
  final _generation = LedgerCoordinator.generation;
  bool _isLoading = false;
  bool _saveInProgress = false;
  bool _hasOcrResult = false; // 是否有 OCR 识别结果
  String? _loadError;
  int _loadRequest = 0;

  @override
  void initState() {
    super.initState();
    _selectedOrderIds = widget.effectiveInitialOrderIds;
    // Handle initial file path from share
    if (widget.initialFilePath != null) {
      _filePath = widget.initialFilePath;
      _isPdf = widget.initialFilePath!.toLowerCase().endsWith('.pdf');
    }
    if (widget.invoiceId != null) {
      _loadInvoice();
    }
  }

  @override
  void didUpdateWidget(InvoiceEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当导航到新的发票时（例如继续添加下一个），重置所有状态
    if (oldWidget.initialFilePath != widget.initialFilePath ||
        oldWidget.invoiceId != widget.invoiceId ||
        oldWidget.initialOrderId != widget.initialOrderId ||
        oldWidget.initialOrderIds.join(',') !=
            widget.initialOrderIds.join(',')) {
      _resetState();
    }
  }

  void _resetState() {
    _formKey.currentState?.reset();
    // 清空输入框
    _invoiceNumberController.clear();
    _amountController.clear();
    _sellerNameController.clear();

    // 重置状态
    setState(() {
      _loadRequest++;
      _loadError = null;
      _loadedInvoice = null;
      _initialOrderIds = {};
      _invoiceDate = null;
      _selectedOrderIds = widget.effectiveInitialOrderIds;
      _approvedTransferOrderIds.clear();
      _filePath = widget.initialFilePath;
      _isPdf = widget.initialFilePath?.toLowerCase().endsWith('.pdf') ?? false;
      _hasOcrResult = false;
    });

    // 如果是编辑模式，加载数据
    if (widget.invoiceId != null) {
      _loadInvoice();
    }
  }

  @override
  void dispose() {
    _invoiceNumberController.dispose();
    _amountController.dispose();
    _sellerNameController.dispose();
    super.dispose();
  }

  Future<void> _loadInvoice() async {
    final request = ++_loadRequest;
    final id = widget.invoiceId!;
    if (_loadError != null) setState(() => _loadError = null);
    try {
      final repository = ref.read(invoiceRepositoryProvider);
      final invoice = await repository.getById(id);
      if (!mounted || request != _loadRequest) return;
      if (invoice == null) {
        setState(() => _loadError = '发票不存在或已被删除');
        return;
      }
      final orderIds = await repository.getOrderIdsForInvoice(id);
      if (!mounted || request != _loadRequest) return;
      setState(() {
        _loadedInvoice = invoice;
        _initialOrderIds = orderIds.toSet();
        _invoiceNumberController.text = invoice.invoiceNumber;
        _amountController.text = invoice.totalAmount.toStringAsFixed(2);
        _sellerNameController.text = invoice.sellerName;
        _filePath = invoice.imagePath;
        _isPdf = invoice.imagePath.toLowerCase().endsWith('.pdf');
        _selectedOrderIds = orderIds;
        if (invoice.invoiceDate != null && invoice.invoiceDate!.isNotEmpty) {
          _invoiceDate = DateTime.tryParse(invoice.invoiceDate!);
        }
      });
    } catch (e, stackTrace) {
      if (!mounted || request != _loadRequest) return;
      logService.e(LogConfig.moduleUi, '加载发票失败', e, stackTrace);
      setState(() => _loadError = '加载发票失败，请重试');
    }
  }

  Future<void> _pickFile() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _FilePickResult? result;
    try {
      result = await showGlassContentBottomSheet<_FilePickResult>(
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
                  onTap: () => Navigator.pop(
                    context,
                    _FilePickResult(ImageSource.camera, false),
                  ),
                ),
                HyperPreference(
                  leading: const HyperIcon(Icons.photo_library),
                  title: const Text(AppConstants.btnSelectFromGallery),
                  onTap: () => Navigator.pop(
                    context,
                    _FilePickResult(ImageSource.gallery, false),
                  ),
                ),
                HyperPreference(
                  leading: const HyperIcon(Icons.picture_as_pdf),
                  title: const Text(AppConstants.btnSelectPDF),
                  onTap: () =>
                      Navigator.pop(context, _FilePickResult(null, true)),
                ),
              ],
            ),
          ),
        ),
      );

      if (!mounted || result == null) return;
      if (result.isPdf) {
        final pickResult = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf'],
        );
        if (pickResult != null &&
            pickResult.files.single.path != null &&
            mounted) {
          setState(() {
            _filePath = pickResult.files.single.path;
            _isPdf = true;
          });
        }
      } else if (result.imageSource != null) {
        final imageFile = result.imageSource == ImageSource.camera
            ? await _imageService.pickImageFromCamera()
            : await _imageService.pickImageFromGallery();

        if (imageFile != null && mounted) {
          setState(() {
            _filePath = imageFile.path;
            _isPdf = false;
          });
        }
      }
    } on PlatformException catch (e) {
      logService.e(
        LogConfig.moduleUi,
        '选择发票附件失败',
        e.runtimeType,
        StackTrace.current,
      );
      if (mounted) {
        final source = result?.imageSource;
        final isPermissionError =
            e.code.contains('denied') ||
            e.code.contains('restricted') ||
            e.code.contains('permission');
        AppNotice.error(
          context,
          isPermissionError && source == ImageSource.camera
              ? '无法访问相机，请在系统设置中允许相机权限'
              : isPermissionError && source == ImageSource.gallery
              ? '无法访问相册，请在系统设置中允许照片权限'
              : '选择附件失败，请重试',
        );
      }
    } catch (e) {
      logService.e(
        LogConfig.moduleUi,
        '选择发票附件失败',
        e.runtimeType,
        StackTrace.current,
      );
      if (mounted) {
        AppNotice.error(context, '选择附件失败，请重试');
      }
    }
  }

  Future<void> _handleOCR() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final filePath = _filePath;
    if (filePath == null || filePath.isEmpty) {
      AppNotice.warning(context, '请先选择图片或PDF');
      return;
    }

    logService.i(LogConfig.moduleUi, '开始发票 OCR 识别');

    final backendConfig = await _ensureAiBackendConfigured();
    if (backendConfig == null || !mounted) return;

    final isPdf = _isPdf;
    final sendsImage = !isPdf && backendConfig.cloud.isMultimodal;
    final uploadAllowed = await confirmCloudUploadIfNeeded(
      context,
      config: backendConfig,
      content: sendsImage
          ? CloudUploadContent.invoiceImage
          : CloudUploadContent.invoiceText,
    );
    if (!uploadAllowed ||
        !mounted ||
        _filePath != filePath ||
        _isPdf != isPdf) {
      return;
    }

    // Show progress dialog (handles both image and PDF)
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: _InvoiceOcrProgressDialog(
            filePath: filePath,
            approvedConfig: backendConfig,
            isPdf: isPdf,
            onResult: (ocrResult) {
              if (ocrResult?.success == true) {
                setState(() {
                  _hasOcrResult = true;
                  if (ocrResult?.invoiceNumber != null &&
                      ocrResult!.invoiceNumber!.isNotEmpty) {
                    _invoiceNumberController.text = ocrResult.invoiceNumber!;
                  }
                  if (ocrResult?.totalAmount != null &&
                      ocrResult!.totalAmount! > 0) {
                    _amountController.text = ocrResult.totalAmount!
                        .toStringAsFixed(2);
                  }
                  if (ocrResult?.invoiceDate != null &&
                      ocrResult!.invoiceDate!.isNotEmpty) {
                    _invoiceDate = DateTime.tryParse(ocrResult.invoiceDate!);
                  }
                  if (ocrResult?.sellerName != null &&
                      ocrResult!.sellerName!.isNotEmpty) {
                    _sellerNameController.text = ocrResult.sellerName!;
                  }
                });
                logService.i(LogConfig.moduleUi, '发票 OCR 识别成功');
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

  void _showOrderSelector() async {
    // Build the URL with query parameters
    final selectedIdsStr = _selectedOrderIds.join(',');
    final uri = Uri(
      path: '/orders/select',
      queryParameters: {
        if (selectedIdsStr.isNotEmpty) 'selectedIds': selectedIdsStr,
        if (widget.invoiceId != null)
          'excludeInvoiceId': widget.invoiceId.toString(),
      },
    );

    final revision = LedgerCoordinator.revision;
    final result = await context.push<OrderSelectorResult>(
      uri.toString(),
      extra: OrderTransferDraft(
        revision: revision,
        approvedIds: _approvalRevision == revision
            ? Set.unmodifiable(_approvedTransferOrderIds)
            : const {},
        targetLabel: _relationTransferTargetLabel,
      ),
    );

    if (mounted && result != null) {
      setState(() {
        _selectedOrderIds = result.selectedOrderIds;
        _approvalRevision = revision;
        _approvedTransferOrderIds
          ..clear()
          ..addAll(result.approvedTransferOrderIds);
      });
    }
  }

  String get _relationTransferTargetLabel {
    final invoiceNumber = _invoiceNumberController.text.trim();
    if (invoiceNumber.isNotEmpty) return '发票 $invoiceNumber';

    final sellerName = _sellerNameController.text.trim();
    if (sellerName.isNotEmpty) return sellerName;

    return widget.invoiceId == null ? '本次新发票' : '当前发票';
  }

  Future<bool> _confirmPendingRelationTransfers() async {
    if (_selectedOrderIds.isEmpty) return true;

    final orderRepository = ref.read(orderRepositoryProvider);
    final invoiceIdsByOrder = await orderRepository.getInvoiceIdsForOrders(
      _selectedOrderIds,
    );
    final transferOrderIds = _selectedOrderIds
        .where((orderId) {
          if (_approvedTransferOrderIds.contains(orderId)) return false;
          return (invoiceIdsByOrder[orderId] ?? const <int>{}).any(
            (invoiceId) => invoiceId != widget.invoiceId,
          );
        })
        .toList(growable: false);
    if (transferOrderIds.isEmpty) return true;

    final orders = await orderRepository.getByIds(transferOrderIds);
    final ordersById = {
      for (final order in orders)
        if (order.id != null) order.id!: order,
    };
    final sourceInvoiceIds = transferOrderIds
        .expand((orderId) => invoiceIdsByOrder[orderId] ?? const <int>{})
        .where((invoiceId) => invoiceId != widget.invoiceId)
        .toSet();
    final invoiceRepository = ref.read(invoiceRepositoryProvider);
    final sourceInvoices = await Future.wait(
      sourceInvoiceIds.map(invoiceRepository.getById),
    );
    final sourceInvoicesById = {
      for (final invoice in sourceInvoices)
        if (invoice?.id != null) invoice!.id!: invoice,
    };
    final transferItems = [
      for (final orderId in transferOrderIds)
        if (ordersById[orderId] != null)
          InvoiceRelationTransferItem(
            order: ordersById[orderId]!,
            sourceInvoices: (invoiceIdsByOrder[orderId] ?? const <int>{})
                .where((invoiceId) => invoiceId != widget.invoiceId)
                .map((invoiceId) => sourceInvoicesById[invoiceId])
                .whereType<Invoice>()
                .toList(growable: false),
          ),
    ];
    if (transferItems.length != transferOrderIds.length) {
      if (mounted) {
        AppNotice.error(context, '部分订单已不存在，请重新选择关联订单');
      }
      return false;
    }
    if (!mounted) return false;

    final confirmed = await showInvoiceRelationTransferDialog(
      context: context,
      items: transferItems,
      targetLabel: _relationTransferTargetLabel,
    );
    if (confirmed) {
      _approvedTransferOrderIds.addAll(transferOrderIds);
    }
    return confirmed;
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
      final duplicateReport = await _duplicateDetectionService.checkInvoice(
        attachmentPath: _filePath!,
        sellerName: _sellerNameController.text,
        invoiceNumber: _invoiceNumberController.text,
        invoiceDate: _invoiceDate!.toIso8601String(),
        amount: amount,
        existingOrders: await ref.read(orderProvider.notifier).getAll(),
        existingInvoices: await ref.read(invoiceProvider.notifier).getAll(),
        excludeInvoiceId: widget.invoiceId,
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

      final existingInvoice = widget.invoiceId == null
          ? null
          : await ref
                .read(invoiceRepositoryProvider)
                .getById(widget.invoiceId!);
      if (widget.invoiceId != null && existingInvoice == null) {
        if (mounted) {
          AppNotice.error(context, '发票已不存在，请返回后刷新');
        }
        return;
      }

      if (_approvalRevision != revision) _approvedTransferOrderIds.clear();
      _approvalRevision = revision;
      if (!await _confirmPendingRelationTransfers()) return;
      if (!mounted) return;

      final success = await LedgerCoordinator.run(
        () async {
          if (!mounted) return false;
          if (_loadedInvoice != null && existingInvoice != _loadedInvoice) {
            throw const LedgerChanged();
          }
          if (widget.invoiceId != null) {
            final linked = await ref
                .read(invoiceProvider.notifier)
                .getOrderIdsForInvoice(widget.invoiceId!);
            if (linked.length != _initialOrderIds.length ||
                !_initialOrderIds.containsAll(linked)) {
              throw const LedgerChanged();
            }
          }
          // Keep file placement and its database reference together.
          final savedPath = await _fileService.saveReceiptAttachment(
            File(_filePath!),
            isPdf: _isPdf,
            previousPath: existingInvoice?.imagePath,
          );

          final invoice = widget.invoiceId != null
              ? Invoice(
                  id: widget.invoiceId,
                  imagePath: savedPath,
                  invoiceNumber: _invoiceNumberController.text.trim(),
                  invoiceDate: _invoiceDate?.toIso8601String(),
                  totalAmount: amount,
                  sellerName: _sellerNameController.text.trim(),
                  createdAt: existingInvoice!.createdAt,
                  updatedAt: DateTime.now().toIso8601String(),
                )
              : Invoice.create(
                  imagePath: savedPath,
                  invoiceNumber: _invoiceNumberController.text.trim(),
                  invoiceDate: _invoiceDate?.toIso8601String(),
                  totalAmount: amount,
                  sellerName: _sellerNameController.text.trim(),
                );

          return widget.invoiceId != null
              ? await ref
                    .read(invoiceProvider.notifier)
                    .updateInvoice(invoice, orderIds: _selectedOrderIds)
              : await ref
                    .read(invoiceProvider.notifier)
                    .createInvoice(invoice, orderIds: _selectedOrderIds);
        },
        generation: _generation,
        revision: revision,
      );

      if (mounted) {
        if (success) {
          logService.i(LogConfig.moduleUi, '发票保存成功');
          // Clean up temp file after successful save
          if (_filePath != null) {
            _fileService.deleteTempFile(_filePath!);
          }

          AppNotice.success(context, AppConstants.successSaved);

          // 助手草稿和系统分享队列相互独立。
          final isFromShare =
              !widget.fromAssistant && widget.initialFilePath != null;

          if (isFromShare) {
            final shareService = ShareHandlerService();
            shareService.completePendingSharedMedia(widget.initialFilePath!);
            if (shareService.hasPendingSharedMedia) {
              // 还有待处理的文件，显示继续对话框
              _showContinueDialog();
            } else {
              // 已完成全部分享导入。
              context.go('/');
            }
          } else {
            // 用户在表单中换文件时，助手保留原附件。
            context.pop(
              !widget.fromAssistant || _filePath == widget.initialFilePath,
            );
          }
        } else {
          AppNotice.error(context, AppConstants.errorSavingData);
        }
      }
    } on ReceiptFileUnavailable {
      if (mounted) AppNotice.error(context, '发票原件不存在或为空，请重新选择文件');
    } on LedgerChanged catch (error) {
      if (mounted) AppNotice.warning(context, error.toString());
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '保存发票失败', e, stackTrace);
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

  String _orderSelectionLabel() {
    if (_selectedOrderIds.isEmpty) {
      return AppConstants.labelNoOrdersSelected;
    }
    return AppConstants.labelOrdersSelected.replaceAll(
      '{}',
      _selectedOrderIds.length.toString(),
    );
  }

  Future<void> _showSellerNamePicker() async {
    final repository = ref.read(invoiceRepositoryProvider);
    final name = await showReceiptHistoryPicker(
      context,
      invoice: true,
      initialText: _sellerNameController.text,
      load: () async => [
        for (final item in await repository.getSellerNamesWithCount())
          (name: item['seller_name'] as String, count: item['count'] as int),
      ],
    );
    if (mounted && name != null) _sellerNameController.text = name;
  }

  void _showContinueDialog() {
    final service = ShareHandlerService();
    final items = service.pendingSharedMedia;

    if (items == null || items.isEmpty) {
      context.go('/');
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('继续添加'),
        content: Text('还有 ${items.length} 个待处理的文件。\n\n是否继续添加下一个发票？'),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () async {
              Navigator.pop(dialogContext);
              final abandon = await confirmAbandonSharedImport(
                context,
                pendingCount: items.length,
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
              // 获取下一个待处理的文件
              final nextItem = items.first;
              final remainingItems = items.skip(1).toList();

              // 导航到下一个发票编辑页面
              context.go(
                '/invoices/new?sharedPath=${Uri.encodeComponent(nextItem.path)}&remainingCount=${remainingItems.length}',
              );
            },
            child: const Text('继续添加'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.invoiceId != null;
    if (isEditing && _loadedInvoice == null) {
      return ReceiptEditorPlaceholder(
        invoice: true,
        error: _loadError,
        onRetry: _loadInvoice,
      );
    }
    final ocrState = ref.watch(ocrProvider);
    final loaded = _loadedInvoice;
    final originalIds = isEditing
        ? _initialOrderIds
        : widget.effectiveInitialOrderIds.toSet();
    return ReceiptEditor(
      title: isEditing
          ? AppConstants.titleInvoiceEdit
          : AppConstants.titleInvoiceAdd,
      invoice: true,
      formKey: _formKey,
      originalText: {
        _amountController: loaded?.totalAmount.toStringAsFixed(2) ?? '',
        _sellerNameController: loaded?.sellerName ?? '',
        _invoiceNumberController: loaded?.invoiceNumber ?? '',
      },
      otherChanges:
          _filePath != (loaded?.imagePath ?? widget.initialFilePath) ||
          _invoiceDate != DateTime.tryParse(loaded?.invoiceDate ?? '') ||
          originalIds.length != _selectedOrderIds.length ||
          !originalIds.containsAll(_selectedOrderIds),
      ocr: ocrState,
      review: _hasOcrResult,
      saving: _isLoading,
      onSave: _handleSave,
      onPick: _pickFile,
      onRecognize: _handleOCR,
      original: _filePath == null || _filePath!.isEmpty
          ? null
          : InvoiceImagePreview(imagePath: _filePath!, height: 212),

      relations: HyperPreference(
        leading: const HyperIcon(Icons.receipt_long),
        title: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              const Text(AppConstants.labelRelatedOrders),
              Text(
                _orderSelectionLabel(),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: _selectedOrderIds.isEmpty
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
        trailing: const HyperIcon(Icons.chevron_right),
        onTap: _showOrderSelector,
      ),
      fields: [
        AppAmountField(
          label: AppConstants.labelTotalAmount,
          hint: '0.00',
          emphasized: true,
          controller: _amountController,
          required: true,
        ),
        AppDateField(
          label: AppConstants.labelInvoiceDate,
          initialValue: _invoiceDate,
          onChanged: (date) {
            setState(() {
              _invoiceDate = date;
            });
          },
          required: true,
        ),
        ReceiptTextField(
          label: AppConstants.labelSellerName,
          hint: AppConstants.hintSellerName,
          controller: _sellerNameController,
          icon: Icons.store,
          onHistory: _showSellerNamePicker,
        ),
        ReceiptTextField(
          label: AppConstants.labelInvoiceNumber,
          hint: AppConstants.hintInvoiceNumber,
          controller: _invoiceNumberController,
          icon: Icons.description,
        ),
      ],
    );
  }
}

class _FilePickResult {
  final ImageSource? imageSource;
  final bool isPdf;

  _FilePickResult(this.imageSource, this.isPdf);
}

/// Invoice OCR progress dialog widget
class _InvoiceOcrProgressDialog extends ConsumerStatefulWidget {
  final String filePath;
  final bool isPdf;
  final LlmBackendConfig approvedConfig;
  final void Function(OcrResult?) onResult;

  const _InvoiceOcrProgressDialog({
    required this.filePath,
    required this.isPdf,
    required this.approvedConfig,
    required this.onResult,
  });

  @override
  ConsumerState<_InvoiceOcrProgressDialog> createState() =>
      _InvoiceOcrProgressDialogState();
}

class _InvoiceOcrProgressDialogState
    extends ConsumerState<_InvoiceOcrProgressDialog> {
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

    final OcrResult? result;
    if (widget.isPdf) {
      // PDF file: use PDF recognition
      result = await ref
          .read(ocrProvider.notifier)
          .recognizeInvoiceFromPdf(
            widget.filePath,
            approvedConfig: widget.approvedConfig,
          );
    } else {
      // Image file: use image recognition
      result = await ref
          .read(ocrProvider.notifier)
          .recognizeInvoiceWithProgress(
            widget.filePath,
            approvedConfig: widget.approvedConfig,
          );
    }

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
