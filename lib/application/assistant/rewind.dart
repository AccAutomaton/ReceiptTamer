import 'dart:io';

import 'assistant_attachment.dart';
import 'assistant_session.dart';
import 'intake_duplicates.dart';
import 'journal.dart';

/// The visible prefix may belong to a parent branch. Only exact batch IDs
/// recorded on the removed turns participate; timestamps and sequence ranges
/// would also collect discarded branches and unrelated conversations.
class RewindPoint {
  RewindPoint(AssistantSession session, this.keep)
    : branch = session.branch,
      turns = session.turns {
    RangeError.checkValidIndex(keep, turns);
  }

  final String branch;
  final List<AssistantTurn> turns;
  final int keep;

  AssistantTurn get target => turns[keep];
  String get text => target.draft ?? target.question;
  int get count => turns.length - keep;
  Set<String> get batches =>
      turns.skip(keep).map((t) => t.batch).whereType<String>().toSet();

  bool validFor(AssistantSession session) =>
      session.branch == branch &&
      session.pending == null &&
      session.turns.length == turns.length &&
      identical(session.turns[keep], target);

  List<JournalEntry> active(List<JournalEntry> history) {
    final selected = batches;
    return [
      for (final entry in history)
        if (entry.active && selected.contains(entry.batch)) entry,
    ];
  }

  /// A picker cache can expire. Prefer the original and fill missing files
  /// from current journal paths only after the journal transaction finishes.
  Future<List<AssistantAttachment>> recover(List<JournalEntry> history) async {
    final files = <AssistantAttachment>[];
    final hashes = <String>{};
    Future<void> add(AssistantAttachment file, {String? expected}) async {
      if (!file.supported || hashes.contains(expected)) return;
      try {
        final hash = await intakeDigest(file.path);
        if (hash.isEmpty || expected != null && hash != expected) return;
        if (hashes.add(hash)) files.add(file);
      } on FileSystemException {
        // Missing picker files are reported to the user, never recreated.
      }
    }

    for (final file in target.files) {
      await add(file);
    }
    if (target.batch != null && files.length < target.files.length) {
      for (final entry in history.reversed) {
        if (entry.batch == target.batch &&
            entry.path != null &&
            entry.hash != null) {
          await add(AssistantAttachment(entry.path!), expected: entry.hash);
        }
      }
    }
    return files;
  }
}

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
  Iterable<JournalEntry> get protected =>
      entries.where((e) => e.manuallyChanged);
  bool get blocked => external.isNotEmpty || protected.isNotEmpty;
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
