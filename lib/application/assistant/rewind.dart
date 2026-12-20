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

  /// Cache paths can disappear or be reused. Each receipt points back to the
  /// original slots. The retained task may still own an unsaved part of a batch.
  Future<List<AssistantAttachment>> recover(
    List<JournalEntry> history, {
    Iterable<AssistantAttachment> pending = const [],
  }) async {
    final files = <AssistantAttachment>[];
    final hashes = <String>{};
    final copies = <String, List<String>>{};
    if (target.batch != null) {
      for (final entry in history.reversed) {
        if (entry.batch == target.batch &&
            entry.path != null &&
            entry.hash != null) {
          (copies[entry.hash!] ??= []).add(entry.path!);
        }
      }
    }
    final held = <String, List<String>>{};
    if (target.files.any((file) => file.expectedHash != null)) {
      for (final file in pending) {
        if (file.expectedHash case final hash?) {
          (held[hash] ??= []).add(file.path);
        }
      }
    }

    Future<bool> add(AssistantAttachment file) async {
      final expected = file.expectedHash;
      if (!file.supported) return false;
      if (hashes.contains(expected)) return true;
      try {
        final hash = await intakeDigest(file.path);
        if (hash.isEmpty || expected != null && hash != expected) return false;
        if (hashes.add(hash)) files.add(file.recorded(hash));
        return true;
      } on FileSystemException {
        return false;
      }
    }

    for (final file in target.files) {
      if (await add(file)) continue;
      final expected = file.expectedHash;
      if (expected == null) {
        // A legacy receipt with a single original is unambiguous.
        if (target.files.length == 1 && copies.length == 1) {
          await add(
            file.recorded(
              copies.keys.single,
              copyPath: copies.values.single.first,
            ),
          );
        }
        continue;
      }
      for (final path in [...?copies[expected], ...?held[expected]]) {
        if (await add(file.recorded(expected, copyPath: path))) break;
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
