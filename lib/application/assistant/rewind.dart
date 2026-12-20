import 'journal.dart';

/// An order/invoice can only be removed after its links. Recreating a link
/// requires both endpoints. Only show extra steps from the same receipt as
/// part of this operation. Other receipts always need a separate decision.
class RewindSelection {
  RewindSelection(
    List<JournalEntry> requested,
    List<JournalEntry> history, {
    required bool redo,
  }) : entries = [...requested] {
    final included = requested.map((e) => e.seq).toSet();
    final batches = requested.map((e) => e.batch).toSet();
    final refs = <String>{
      for (final e in requested)
        if ((e.kind == 'link') == redo) ...e.references,
    };
    if (refs.isEmpty) return;
    for (final entry in history) {
      if (redo &&
          entry.kind == 'link' &&
          entry.active &&
          !entry.manuallyChanged &&
          !batches.contains(entry.batch) &&
          entry.references.any(refs.contains)) {
        occupied.add(entry);
      }
      if (entry.active == redo ||
          included.contains(entry.seq) ||
          (entry.kind == 'link') == redo ||
          !entry.references.any(refs.contains)) {
        continue;
      }
      if (batches.contains(entry.batch)) {
        together.add(entry);
        entries.add(entry);
      } else {
        external.add(entry);
      }
    }
  }

  final List<JournalEntry> entries;
  final together = <JournalEntry>[];
  final external = <JournalEntry>[];
  final occupied = <JournalEntry>[];
  Iterable<JournalEntry> get protected =>
      entries.where((e) => e.manuallyChanged);
  bool get blocked =>
      occupied.isNotEmpty || external.isNotEmpty || protected.isNotEmpty;
}

Map<String, List<JournalEntry>> journalBatches(List<JournalEntry> entries) {
  final groups = <String, List<JournalEntry>>{};
  for (final entry in entries) {
    (groups[entry.batch] ??= []).add(entry);
  }
  return groups;
}

Map<String, String> receiptStatuses(List<JournalEntry> entries) => {
  for (final group in journalBatches(entries).entries)
    group.key: group.value.every((e) => e.active)
        ? '已保存'
        : group.value.any((e) => e.active)
        ? '部分已撤销'
        : '已撤销',
};
