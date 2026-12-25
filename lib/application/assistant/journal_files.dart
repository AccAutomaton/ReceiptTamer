part of 'journal.dart';

Directory _archive(Directory root) =>
    Directory(p.join(root.path, 'assistant_history'));
File _marker(Directory root, String op) =>
    File(p.join(_archive(root).path, '$op.pending'));
File _target(Directory root, String op, String original) {
  final ext = p.extension(original).toLowerCase();
  if (!AssistantAttachment(original).supported) throw _changed;
  return File(
    p.join(
      root.path,
      ext == '.pdf' ? AppConstants.pdfsFolder : AppConstants.imagesFolder,
      'rt_$op$ext',
    ),
  );
}

File _retained(Directory root, String op, String original) => File(
  p.join(_archive(root).path, '$op${p.extension(original).toLowerCase()}'),
);

Future<void> _check(File file, String digest) async {
  if (digest.isEmpty ||
      !await file.exists() ||
      await intakeDigest(file.path) != digest) {
    throw _changed;
  }
}

/// Write a private intent before copying. Cleanup only derives names from a
/// validated operation UUID, never from an arbitrary path in the intent.
Future<void> _copyChecked(
  Directory root,
  String op,
  File source,
  File target,
  String hash,
) async {
  await _check(source, hash);
  if (await target.exists()) {
    await _check(target, hash);
    return;
  }
  await _archive(root).create(recursive: true);
  final marker = _marker(root, op);
  await marker.writeAsString(p.extension(target.path), flush: true);
  await target.parent.create(recursive: true);
  await target.create(exclusive: true);
  final sink = target.openWrite();
  try {
    await sink.addStream(source.openRead());
    await sink.flush();
  } finally {
    await sink.close();
  }
  await _check(target, hash);
}

Future<bool> _referenced(DatabaseExecutor db, File file) async {
  for (final table in ['orders', 'invoices']) {
    if ((await db.query(
      table,
      columns: ['id'],
      where: 'image_path=?',
      whereArgs: [file.path],
      limit: 1,
    )).isNotEmpty) {
      return true;
    }
  }
  return false;
}

Future<void> _finishFile(Database db, Directory root, String op) async {
  try {
    final marker = _marker(root, op);
    if (!await marker.exists()) return;
    final ext = await marker.readAsString();
    final active = _target(root, op, 'x$ext');
    final recovery = _retained(root, op, active.path);
    final rows = await db.query(_table, where: 'op=?', whereArgs: [op]);
    if (rows.isNotEmpty) {
      final entry = JournalEntry._(rows.single, '', root);
      await _check(File(entry.path!), entry.hash!);
    }
    if (await active.exists() &&
        !await _referenced(db, active) &&
        (rows.isEmpty || rows.single['active'] == 0)) {
      await active.delete();
    }
    if (await recovery.exists() &&
        (rows.isEmpty || rows.single['active'] == 1)) {
      await recovery.delete();
    }
    await marker.delete();
  } catch (_) {
    // Uncertain commit or unavailable storage. Retain both files; reconcile on
    // the next launch without changing the result of a successful transaction.
  }
}

Future<Set<String>> _journalOriginals(
  DatabaseExecutor db, {
  int? cutoff,
}) async {
  final paths = <String>{};
  for (final row in await db.query(
    _table,
    columns: ['payload'],
    where: cutoff == null
        ? "kind IN ('order','invoice')"
        : "at_ms<? AND kind IN ('order','invoice')",
    whereArgs: cutoff == null ? null : [cutoff],
  )) {
    final raw = row['payload'];
    if (raw is! String) continue;
    try {
      final payload = jsonDecode(raw);
      if (payload case {'row': {'image_path': String path}}) paths.add(path);
    } on FormatException {
      // Malformed legacy records do not identify a safe file to remove.
    }
  }
  return paths;
}

Future<void> _reconcile(Database db, Directory root, DateTime now) async {
  final cutoff = now.subtract(_lifetime).millisecondsSinceEpoch;
  final expired = await _journalOriginals(db, cutoff: cutoff);
  await db.delete(_table, where: 'at_ms<?', whereArgs: [cutoff]);
  await ReceiptMedia.reclaim(db, expired, directory: root);
  await _pruneJournalCopies(db, root);
}

Future<void> _pruneJournalCopies(
  Database db,
  Directory root, {
  bool replaced = false,
}) async {
  final dir = _archive(root);
  if (await FileSystemEntity.type(dir.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }
  final valid = RegExp(
    '^([a-f0-9-]{36})\\.(pending|${AssistantAttachment.storedExtensions.join('|')})\$',
  );
  final files = await dir
      .list(followLinks: false)
      .where((e) => e is File)
      .toList();
  for (final f in files) {
    final m = valid.firstMatch(p.basename(f.path));
    if (m == null) continue;
    final op = m[1]!;
    // Old markers do not authorize cleanup in a replacement ledger. Only
    // remove the marker itself and retained copies in the private archive.
    if (replaced) {
      await f.delete();
    } else if (m[2] == 'pending') {
      await _finishFile(db, root, op);
    } else if ((await db.query(
          _table,
          columns: ['seq'],
          where: 'op=?',
          whereArgs: [op],
        )).isEmpty &&
        await f.exists()) {
      await f.delete();
    }
  }
}
