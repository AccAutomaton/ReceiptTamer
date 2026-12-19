import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

typedef ReceiptNameCount = ({String name, int count});

/// Search filters the local, frequency-sorted options. A dismissed picker
/// never replaces text that has already been typed into the form.
Future<String?> showReceiptHistoryPicker(
  BuildContext context, {
  required bool invoice,
  required List<ReceiptNameCount> options,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassContentBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    avoidKeyboard: true,
    builder: (_) => _History(invoice: invoice, options: options),
  );
}

class _History extends StatefulWidget {
  const _History({required this.invoice, required this.options});
  final bool invoice;
  final List<ReceiptNameCount> options;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  final _query = TextEditingController();
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final invoice = widget.invoice;
    final type = invoice ? '销售方' : '店铺';
    final theme = Theme.of(context);
    final keyword = _query.text.trim().toLowerCase();
    final choices = keyword.isEmpty
        ? widget.options
        : widget.options
              .where((e) => e.name.toLowerCase().contains(keyword))
              .toList(growable: false);
    final empty = invoice ? '还没有开过发票的销售方' : '还没有吃过的店铺';
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .75,
        ),
        child: CustomScrollView(
          shrinkWrap: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '选择$type',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
            if (widget.options.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: AppTextField(
                    controller: _query,
                    prefixIcon: const HyperIcon(Icons.search),
                    hint: '搜索$type',
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : HyperIconAction(
                            tooltip: '清空搜索',
                            icon: const HyperIcon(Icons.cancel),
                            onPressed: () => setState(_query.clear),
                          ),
                  ),
                ),
              ),
            if (choices.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 30,
                    horizontal: 8,
                  ),
                  child: Text(
                    keyword.isEmpty ? empty : '没有匹配的$type',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
            SliverList.separated(
              itemCount: choices.length,
              separatorBuilder: (_, _) =>
                  const HyperDivider(height: 1, indent: 12, endIndent: 12),
              itemBuilder: (context, i) {
                final item = choices[i];
                return HyperPreference(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(item.name),
                        Text(
                          '${invoice ? '开过' : '吃过'} ${item.count} 次',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  onTap: () => Navigator.pop(context, item.name),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
