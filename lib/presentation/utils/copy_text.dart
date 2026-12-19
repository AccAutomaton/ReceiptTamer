import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/common/app_notice.dart';

const _storage = OptionalMethodChannel('com.acautomaton.receipt.tamer/storage');

Future<void> copyText(BuildContext context, String value, String label) async {
  try {
    await Clipboard.setData(ClipboardData(text: value));
    // Modern Android confirms the copy next to its clipboard preview.
    final systemPreview = await _storage.invokeMethod<bool>(
      'showsClipboardPreview',
    );
    if (systemPreview == true) return;
    if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
      AppNotice.success(context, '已复制$label');
    }
  } on PlatformException {
    if (context.mounted) AppNotice.error(context, '复制失败');
  }
}
