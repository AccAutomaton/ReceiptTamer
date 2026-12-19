import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

typedef ReceiptNameCount = ({String name, int count});

/// Search filters the local, frequency-sorted options. A dismissed picker
/// never replaces text that has already been typed into the form.
Future<String?> showReceiptHistoryPicker(
  BuildContext context, {
  required bool invoice,
  required Future<List<ReceiptNameCount>> Function() load,
  String initialText = '',
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassContentBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    avoidKeyboard: true,
    builder: (_) =>
        _HistoryLoader(invoice: invoice, load: load, initialText: initialText),
  );
}

class _HistoryLoader extends StatefulWidget {
  const _HistoryLoader({
    required this.invoice,
    required this.load,
    required this.initialText,
  });
  final bool invoice;
  final String initialText;
  final Future<List<ReceiptNameCount>> Function() load;
  @override
  State<_HistoryLoader> createState() => _HistoryLoaderState();
}

class _HistoryLoaderState extends State<_HistoryLoader> {
  late Future<List<ReceiptNameCount>> _options = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _options,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: GlassActionTile(
              icon: Icons.refresh,
              title: '读取历史失败，点按重试',
              onTap: () => setState(() {
                _options = widget.load();
              }),
            ),
          ),
        );
      }
      if (!snapshot.hasData) {
        return const SafeArea(
          top: false,
          child: SizedBox(height: 112, child: Center(child: HyperProgress())),
        );
      }
      return _History(
        invoice: widget.invoice,
        options: snapshot.requireData,
        initialText: widget.initialText,
      );
    },
  );
}

class _History extends StatefulWidget {
  const _History({
    required this.invoice,
    required this.options,
    required this.initialText,
  });
  final String initialText;
  final bool invoice;
  final List<ReceiptNameCount> options;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  late final TextEditingController _query;
  @override
  void initState() {
    super.initState();
    final text = widget.initialText.trim();
    final exact = widget.options.any((e) => e.name == text);
    _query = TextEditingController(text: exact ? '' : text);
  }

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
    final typed = _query.text.trim();
    final keyword = typed.toLowerCase();
    final choices = keyword.isEmpty
        ? widget.options
        : widget.options
              .where((e) => e.name.toLowerCase().contains(keyword))
              .toList(growable: false);
    final canUse = typed.isNotEmpty && !choices.any((e) => e.name == typed);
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
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: AppTextField(
                  controller: _query,
                  prefixIcon: const HyperIcon(Icons.search),
                  hint: '搜索或输入$type',
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (value) {
                    final name = value.trim();
                    if (name.isNotEmpty &&
                        (choices.isEmpty ||
                            choices.any((e) => e.name == name))) {
                      Navigator.pop(context, name);
                    }
                  },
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
            if (choices.isEmpty && !canUse)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 30,
                    horizontal: 8,
                  ),
                  child: Text(
                    '暂无历史$type',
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
                          '${item.count} ${invoice ? '张发票' : '笔订单'}',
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
            if (canUse)
              SliverToBoxAdapter(
                child: GlassActionTile(
                  icon: Icons.add,
                  title: '使用“$typed”',
                  onTap: () => Navigator.pop(context, typed),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
