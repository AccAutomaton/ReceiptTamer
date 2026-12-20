import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'hyper_symbols.dart';

/// Existing icon identifiers are semantic keys. Use OS4 vectors, with local
/// Miuix paths for document, assistant and navigation symbols missing upstream.
class HyperIcon extends StatelessWidget {
  const HyperIcon(this.icon, {super.key, this.color, this.size});
  final IconData? icon;
  final Color? color;
  final double? size;

  static MiuixVectorIcon? symbol(IconData? icon) {
    const os = MiuixIcons.os4;
    return switch (icon) {
      Icons.add || Icons.add_rounded => os.add,
      Icons.note_add_outlined || Icons.add_circle_outline => os.addCircle,
      Icons.add_photo_alternate => os.addCircle,
      Icons.close ||
      Icons.close_rounded ||
      Icons.cancel_rounded ||
      Icons.cancel => os.close,
      Icons.clear || Icons.clear_rounded => os.clear,
      Icons.chevron_right || Icons.chevron_right_rounded => os.chevronForward,
      Icons.chevron_left => os.chevronBackward,
      Icons.edit || Icons.edit_square => os.edit,
      Icons.edit_note || Icons.edit_note_rounded => os.edit,
      Icons.search || Icons.search_rounded => os.search,
      Icons.manage_search_rounded => os.searchDevice,
      Icons.document_scanner || Icons.document_scanner_outlined => os.aiScan,
      Icons.camera_alt => HyperSymbols.camera,
      Icons.filter_list => os.filter,
      Icons.tune_rounded || Icons.tune_outlined => os.tune,
      Icons.rotate_left => os.rotateLeft,
      Icons.refresh || Icons.refresh_rounded => os.refresh,
      Icons.info_outline || Icons.info_outline_rounded => os.info,
      Icons.error_outline ||
      Icons.error_outline_rounded ||
      Icons.warning_amber_rounded ||
      Icons.warning_amber => os.report,
      Icons.calendar_month ||
      Icons.calendar_month_outlined ||
      Icons.calendar_today ||
      Icons.calendar_today_outlined ||
      Icons.event ||
      Icons.today ||
      Icons.date_range ||
      Icons.date_range_rounded ||
      Icons.date_range_outlined => HyperSymbols.calendar,
      Icons.history_outlined || Icons.history_rounded => os.recent,
      Icons.delete || Icons.delete_outline || Icons.delete_sweep => os.delete,
      Icons.share || Icons.share_outlined => os.share,
      Icons.check ||
      Icons.check_rounded ||
      Icons.check_circle ||
      Icons.check_circle_rounded ||
      Icons.check_circle_outline ||
      Icons.check_circle_outline_rounded ||
      Icons.task_alt => os.ok,
      Icons.done_all || Icons.done_all_rounded => os.selectAll,
      Icons.notifications_outlined ||
      Icons.notifications_active_outlined => os.notifications,
      Icons.description ||
      Icons.description_outlined ||
      Icons.article_rounded ||
      Icons.insert_drive_file => os.file,
      Icons.picture_as_pdf || Icons.picture_as_pdf_outlined => os.convertFile,
      Icons.receipt_long ||
      Icons.receipt_long_outlined ||
      Icons.receipt_long_rounded => os.notes,
      Icons.receipt => os.coupon,
      Icons.store || Icons.storefront => os.store,
      Icons.link || Icons.link_rounded => os.link,
      Icons.folder_open ||
      Icons.folder ||
      Icons.folder_zip ||
      Icons.folder_zip_outlined => os.folder,
      Icons.inbox_outlined || Icons.move_to_inbox_outlined => os.fileDownloads,
      Icons.download ||
      Icons.file_download ||
      Icons.cloud_download_outlined => os.download,
      Icons.image || Icons.image_outlined => os.image,
      Icons.photo_library || Icons.photo_library_outlined => os.photos,
      Icons.payments_outlined => os.bankCards,
      Icons.list || Icons.list_alt => os.listView,
      Icons.select_all => os.selectAll,
      Icons.content_paste_rounded => os.paste,
      Icons.copy || Icons.copy_outlined => os.copy,
      Icons.backup || Icons.backup_outlined => os.backup,
      Icons.restore => os.reset,
      Icons.lock_outline ||
      Icons.lock_outline_rounded ||
      Icons.privacy_tip_outlined => os.lock,
      Icons.undo_rounded => os.undo,
      Icons.redo_rounded => os.redo,
      Icons.memory => os.memoryFunction,
      Icons.system_update || Icons.install_mobile => os.update,
      Icons.visibility_outlined => os.show,
      Icons.expand_more_rounded ||
      Icons.expand_more ||
      Icons.arrow_drop_down ||
      Icons.keyboard_arrow_down ||
      Icons.keyboard_arrow_down_rounded => os.chevronForward,
      Icons.expand_less => os.chevronForward,
      Icons.merge => os.merge,
      Icons.settings => os.settings,
      Icons.send_rounded => os.send,
      Icons.access_time => os.timer,
      Icons.remove_circle_outline => os.remove,
      Icons.cloud_outlined => os.cloudFill,
      Icons.storage_outlined => os.layers,
      Icons.table_chart || Icons.table_chart_rounded => os.gridView,
      Icons.swap_horiz ||
      Icons.swap_horiz_rounded ||
      Icons.compare_arrows => os.replace,
      Icons.edit_calendar => os.months,
      Icons.arrow_back || Icons.arrow_back_rounded => os.back,
      Icons.arrow_forward || Icons.arrow_forward_rounded => os.back,
      Icons.hourglass_bottom => os.stopwatch,
      Icons.open_in_new || Icons.open_in_new_rounded => os.forward,
      Icons.rule_folder_outlined => os.tasks,
      Icons.format_clear => HyperSymbols.eraser,
      Icons.cleaning_services_outlined => os.delete,
      Icons.sync_problem => os.report,
      Icons.cloud_off ||
      Icons.cloud_off_outlined => os.insufficientCloudStorageSpace,
      Icons.history => os.recent,
      Icons.folder_open_outlined || Icons.folder_off_outlined => os.folder,
      Icons.arrow_upward => os.back,
      Icons.android => os.update,
      Icons.flip => os.replace,
      Icons.filter_alt_off => os.filter,
      Icons.search_off => os.search,
      Icons.broken_image_outlined => os.image,
      Icons.insert_drive_file_outlined => os.file,
      Icons.link_off => os.link,
      Icons.edit_outlined => os.edit,
      Icons.storefront_outlined => os.store,
      Icons.auto_awesome_outlined ||
      Icons.auto_awesome_rounded => HyperSymbols.sparkle,
      Icons.home_outlined => HyperSymbols.home,
      Icons.stop_rounded => HyperSymbols.stop,
      Icons.restaurant_rounded => HyperSymbols.meal,
      Icons.circle_outlined => HyperSymbols.circle,
      Icons.code_outlined => HyperSymbols.code,
      Icons.phone_android => HyperSymbols.handset,
      Icons.open_in_full => HyperSymbols.fullSize,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final inherited = IconTheme.of(context);
    final side = size ?? inherited.size ?? 24;
    if (icon == null) return SizedBox.square(dimension: side);
    final vector = symbol(icon);
    final tint =
        color ?? inherited.color ?? Theme.of(context).colorScheme.onSurface;
    final glyph = MiuixIcon(
      vector: vector,
      icon: vector == null ? icon : null,
      size: side,
      tint: tint,
    );
    if (icon == Icons.link_off ||
        icon == Icons.filter_alt_off ||
        icon == Icons.search_off ||
        icon == Icons.folder_off_outlined ||
        icon == Icons.broken_image_outlined) {
      return Stack(
        alignment: Alignment.center,
        children: [
          ClipPath(clipper: const HyperOffClipper(), child: glyph),
          MiuixIcon(vector: HyperSymbols.slash, tint: tint, size: side),
        ],
      );
    }
    final rotation = switch (icon) {
      Icons.arrow_upward => 1,
      Icons.arrow_forward || Icons.arrow_forward_rounded => 2,
      Icons.expand_more_rounded ||
      Icons.expand_more ||
      Icons.arrow_drop_down ||
      Icons.keyboard_arrow_down ||
      Icons.keyboard_arrow_down_rounded => 1,
      Icons.expand_less => 3,
      _ => 0,
    };
    if (rotation == 0) return glyph;
    return RotatedBox(quarterTurns: rotation, child: glyph);
  }
}
