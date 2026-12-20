import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/receipt_source.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/providers/ocr_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';

/// The manual order and invoice routes own all draft data and validation.
class ReceiptEditor extends StatelessWidget {
  const ReceiptEditor({
    super.key,
    required this.title,
    required this.invoice,
    required this.formKey,
    required this.originalText,
    required this.otherChanges,
    required this.ocr,
    required this.review,
    required this.saving,
    required this.onSave,
    required this.onPick,
    required this.onRecognize,
    required this.preparing,
    required this.fields,
    this.original,
    this.relations,
  });

  final String title;
  final bool invoice;
  final GlobalKey<FormState> formKey;
  final Map<TextEditingController, String> originalText;
  final bool otherChanges;
  final OcrState ocr;
  final bool review;
  final bool saving;
  final VoidCallback onSave;
  final VoidCallback onPick;
  final VoidCallback onRecognize;
  final bool preparing;
  final Widget? original;
  final Widget? relations;
  final List<Widget> fields;

  /// A manual transcription can still be useful without a printable original.
  /// Make that choice explicit and preserve all fields on replacement.
  static Future<bool> confirmSource(
    BuildContext context, {
    required String path,
    required bool pdf,
    required Future<void> Function() choose,
  }) async {
    final problem = await receiptSourceIssue(path, pdf: pdf);
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    if (problem == null) return true;
    final missing = problem == ReceiptSourceIssue.missing;
    final keep = await showDialog<bool>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        title: Text(missing ? '原件不可用' : '原件可能无法导出'),
        scrollable: true,
        content: Text('${problem.message}。\n更换原件会保留已填内容。'),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialog, missing ? null : true),
            child: Text(missing ? '取消' : '仍然保存'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('重新选择'),
          ),
        ],
      ),
    );
    if (keep == false && context.mounted) await choose();
    return keep == true;
  }

  static bool validate(GlobalKey<FormState> key) {
    final form = key.currentState;
    if (form == null) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    final invalid = form.validateGranularly();
    if (invalid.isEmpty) return true;

    final first = invalid.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!first.mounted || !first.hasError) return;
      final context = first.context;
      Scrollable.ensureVisible(
        context,
        alignment: .10,
        duration: AppMotion.adaptive(context, AppMotion.standard),
      );
    });
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final tight = media.viewInsets.bottom > 0 || media.size.height < 450;
    final checking = preparing && ModalRoute.isCurrentOf(context) != false;
    final busy = checking || ocr.isLoading || ocr.isModelLoading;
    final scheme = Theme.of(context).colorScheme;
    final source = invoice ? '发票文件' : '订单图片';
    final form = Form(
      key: formKey,
      child: ReceiptPage(
        invoice: invoice,
        bar: HyperBar(
          title: Text(title),
          actions: [
            if (tight)
              HyperIconAction(
                tooltip: AppConstants.btnSave,
                tone: HyperToolTone.filled,
                onPressed: saving ? null : onSave,
                icon: saving
                    ? const HyperProgress()
                    : const HyperIcon(Icons.check),
              ),
          ],
        ),
        footer: tight
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 612),
                      child: AppButton(
                        text: AppConstants.btnSave,
                        onPressed: onSave,
                        isLoading: saving,
                        isFullWidth: true,
                        borderRadius: 30,
                      ),
                    ),
                  ),
                ),
              ),
        children: [
          FormField<void>(
            validator: (_) => original != null
                ? null
                : invoice
                ? '请选择发票图片或 PDF'
                : '请选择订单图片',
            builder: (field) => AppCard(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.all(6),
              borderRadius: BorderRadius.circular(26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (original != null) ...[
                    Semantics(label: source, child: original),
                    const SizedBox(height: 6),
                  ],
                  LayoutBuilder(
                    builder: (context, box) {
                      final pick = _OriginalAction(
                        label: invoice ? '选择文件' : '选择图片',
                        hint: invoice ? '发票文件，图片或 PDF' : source,
                        icon: FeatureIcon(
                          invoice
                              ? Icons.folder_open
                              : Icons.photo_library_outlined,
                          color: invoice
                              ? FeatureIcon.orange
                              : FeatureIcon.blue,
                        ),
                        onPressed: saving || busy ? null : onPick,
                      );
                      final recognize = _OriginalAction(
                        label: checking && !ocr.isLoading
                            ? '准备识别…'
                            : ocr.isLoading
                            ? '识别中…'
                            : ocr.isModelLoading
                            ? '模型加载中…'
                            : AppConstants.btnOCR,
                        icon: busy
                            ? const SizedBox.square(
                                dimension: 28,
                                child: HyperProgress(strokeWidth: 2),
                              )
                            : const FeatureIcon(
                                Icons.document_scanner_outlined,
                                color: FeatureIcon.indigo,
                              ),
                        onPressed: saving || busy ? null : onRecognize,
                      );
                      final measure = TextPainter(
                        textDirection: Directionality.of(context),
                        textScaler: media.textScaler,
                        maxLines: 1,
                      );
                      bool fits(String value) {
                        measure.text = TextSpan(
                          text: value,
                          style: Theme.of(context).textTheme.titleMedium,
                        );
                        measure.layout();
                        return measure.width.ceil() + 61 <= box.maxWidth / 2;
                      }

                      final sideBySide =
                          fits(pick.label) && fits(recognize.label);
                      measure.dispose();
                      if (!sideBySide) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [pick, recognize],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: pick),
                          SizedBox(
                            height: 30,
                            child: MiuixVerticalDivider(
                              color: AppEntityTokens.borderFor(context),
                            ),
                          ),
                          Expanded(child: recognize),
                        ],
                      );
                    },
                  ),
                  if (original == null && field.hasError)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                      child: _InputError(field.errorText!),
                    ),
                ],
              ),
            ),
          ),
          if (relations != null) ...[
            const SizedBox(height: 12),
            AppCard(
              margin: EdgeInsets.zero,
              padding: EdgeInsets.zero,
              child: relations!,
            ),
          ],
          const SizedBox(height: 12),
          AppCard(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.all(16),
            borderRadius: BorderRadius.circular(26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (review)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Row(
                        children: [
                          HyperIcon(
                            Icons.info_outline,
                            size: 20,
                            color: scheme.tertiary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '识别结果可能有误，请核对后保存',
                              style: TextStyle(color: scheme.tertiary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                for (final (index, field) in fields.indexed) ...[
                  if (index > 0) const SizedBox(height: 16),
                  Semantics(container: true, child: field),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return ReceiptDraftGuard(
      originalText: originalText,
      otherChanges: otherChanges,
      saving: saving,
      child: AbsorbPointer(absorbing: saving || preparing, child: form),
    );
  }
}

class ReceiptDraftGuard extends StatelessWidget {
  const ReceiptDraftGuard({
    super.key,
    required this.originalText,
    required this.otherChanges,
    required this.child,
    this.saving = false,
  });

  final Map<TextEditingController, String> originalText;
  final bool otherChanges;
  final bool saving;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(originalText.keys.toList(growable: false)),
      builder: (context, form) {
        final changed =
            otherChanges ||
            originalText.entries.any(
              (e) => e.key.text.trim() != e.value.trim(),
            );
        return PopScope(
          canPop: !saving && !changed,
          onPopInvokedWithResult: (popped, _) async {
            if (popped ||
                saving ||
                !changed ||
                ModalRoute.of(context)?.isCurrent != true) {
              return;
            }
            FocusManager.instance.primaryFocus?.unfocus();
            final leave = await showDialog<bool>(
              context: context,
              builder: (dialog) => GlassAlertDialog(
                title: const Text('放弃本次修改？'),
                actions: [
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('继续编辑'),
                  ),
                  HyperAction(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('放弃修改'),
                  ),
                ],
              ),
            );
            if (leave == true &&
                context.mounted &&
                ModalRoute.of(context)?.isCurrent == true) {
              Navigator.pop(context);
            }
          },
          child: form!,
        );
      },
      child: child,
    );
  }
}

class _OriginalAction extends StatelessWidget {
  const _OriginalAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.hint,
  });
  final String label;
  final String? hint;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      enabled: onPressed != null,
      onTap: onPressed,
      label: label,
      hint: hint,
      child: HyperPress(
        onTap: onPressed,
        scale: .965,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon,
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InputError extends StatelessWidget {
  const _InputError(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      ),
    );
  }
}

class MealTimeField extends StatelessWidget {
  const MealTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.onClear,
    this.required = true,
  });
  final VoidCallback? onClear;
  final bool required;
  final MealTime? value;
  final ValueChanged<MealTime> onChanged;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FormField<MealTime>(
      validator: (_) => required && value == null ? '请选择用餐时段' : null,
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              text: AppConstants.labelMealTime,
              children: [
                if (required)
                  TextSpan(
                    text: ' *',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
              ],
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 7),
          HyperSegments<MealTime>(
            options: {
              for (final time in MealTime.values)
                time: DateFormatter.mealTimeToDisplayName(time),
            },
            selected: value,
            onClear: onClear,
            onChanged: onChanged,
          ),
          if (value == null && field.hasError) ...[
            const SizedBox(height: 5),
            _InputError(field.errorText!),
          ],
        ],
      ),
    );
  }
}

/// The route controls cancellation and isolates discarded recognition results.
class ReceiptRecognitionStatus extends StatelessWidget {
  const ReceiptRecognitionStatus({
    super.key,
    required this.ocr,
    required this.cancelled,
    required this.cloud,
    required this.onCancel,
  });
  final OcrState ocr;
  final bool cancelled;
  final bool cloud;
  final VoidCallback onCancel;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stage = cancelled
        ? '正在安全结束识别'
        : switch (ocr.stage) {
            OcrStage.ocrRecognizing => '正在识别文本',
            OcrStage.imageRecognizing => '正在理解图片',
            OcrStage.llmParsing => '正在解析文本',
            OcrStage.idle => '准备中',
          };
    final progress = ocr.progress.clamp(0.0, 1.0);
    final direct = ocr.stage == OcrStage.imageRecognizing;
    final parsing = ocr.stage == OcrStage.llmParsing;
    Widget step(String name, bool active, bool done) {
      final ink = active || done
          ? theme.colorScheme.primary
          : theme.colorScheme.onSurfaceVariant;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (done) ...[
            HyperIcon(Icons.check_circle, size: 18, color: ink),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              name,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: ink,
                fontWeight: active ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      );
    }

    return GlassAlertDialog(
      title: Semantics(liveRegion: true, child: Text(stage)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!cancelled)
            Text(
              '${(progress * 100).toInt()}%',
              style: AppTypography.amount(context, fontSize: 36),
            ),
          const SizedBox(height: 10),
          HyperProgress.line(value: cancelled ? null : progress),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 20,
            runSpacing: 8,
            children: [
              if (direct)
                step('图片理解', true, progress >= 1)
              else ...[
                step(
                  'OCR 识别',
                  ocr.stage == OcrStage.ocrRecognizing,
                  progress > .21 || parsing,
                ),
                step('模型解析', parsing, progress >= 1),
              ],
            ],
          ),
          if (cancelled) ...[
            const SizedBox(height: 14),
            Text(cloud ? '结果不会写入表单。已发出的云端请求仍可能产生费用。' : '结果不会写入表单。'),
          ],
        ],
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: cancelled ? null : onCancel,
          child: Text(cancelled ? '正在结束' : '取消识别'),
        ),
      ],
    );
  }
}

/// Keep the form and its save action unavailable until the record and its
/// relationships have both arrived.
class ReceiptEditorPlaceholder extends StatelessWidget {
  const ReceiptEditorPlaceholder({
    super.key,
    required this.invoice,
    required this.error,
    required this.onRetry,
  });
  final bool invoice;
  final String? error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => GlassPageScaffold(
    appBar: HyperBar(
      title: Text(
        invoice ? AppConstants.titleInvoiceEdit : AppConstants.titleOrderEdit,
      ),
    ),
    body: error == null
        ? const Center(child: HyperProgress())
        : EmptyState(
            icon: invoice
                ? Icons.description_outlined
                : Icons.receipt_long_outlined,
            title: error!,
            actionLabel: '重新加载',
            actionIcon: Icons.refresh,
            onAction: onRetry,
          ),
  );
}

/// Long names and identifiers may wrap on screen. Pasting still produces a
/// single value, with no line breaks in the ledger or its exports.
class ReceiptTextField extends StatelessWidget {
  const ReceiptTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    required this.icon,
    this.onHistory,
  });
  final String label;
  final String hint;
  final TextEditingController controller;
  final IconData icon;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) => AppTextField(
    label: label,
    hint: hint,
    controller: controller,
    keyboardType: TextInputType.text,
    minLines: 1,
    maxLines: 4,
    autocorrect: onHistory != null,
    enableSuggestions: onHistory != null,
    textInputAction: onHistory == null
        ? TextInputAction.done
        : TextInputAction.next,
    inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
    prefixIcon: Center(
      widthFactor: 1,
      heightFactor: 1,
      child: HyperIcon(
        icon,
        size: 21,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
    suffixIcon: onHistory == null
        ? null
        : HyperIconAction(
            icon: const HyperIcon(Icons.arrow_drop_down),
            onPressed: onHistory,
            tooltip: '从历史记录选择',
          ),
  );
}
