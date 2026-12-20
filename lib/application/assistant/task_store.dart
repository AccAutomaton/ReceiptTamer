import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../data/services/ledger_coordinator.dart';
import 'assistant_attachment.dart';
import 'intake.dart';
import 'intake_request.dart';
import 'intake_duplicates.dart' show intakeDigest;

class TaskStoreException implements Exception {
  const TaskStoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _invalid = TaskStoreException('任务已变化或失效，请重新查看。');
const _badFile = TaskStoreException('任务附件缺失或已变化，请重新选择。');
const _unavailable = TaskStoreException('本机任务存储不可用，请检查可用空间。');
const _working = {'preparing', 'reading', 'checking'};
const _phases = {..._working, 'waiting', 'failed', 'stopped', 'completed'};
final _uuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',
);
final _hash = RegExp(r'^[a-f0-9]{64}$');

class AssistantTask {
  AssistantTask._({
    required this.id,
    required this.ledger,
    required this.branch,
    required this.turn,
    required this.request,
    required this.generation,
    required this.phase,
    required this.done,
    required this.createdAt,
    required this.updatedAt,
    required List<AssistantAttachment> files,
    required List<String> hashes,
    required List<IntakeDraft> drafts,
    required this._epoch,
    this._predecessor,
  }) : files = List.unmodifiable(files),
       drafts = List.unmodifiable(drafts),
       _hashes = List.unmodifiable(hashes) {
    if (!_uuid.hasMatch(id) ||
        ledger.trim().isEmpty ||
        branch.trim().isEmpty ||
        turn < 0 ||
        generation < 1 ||
        !_phases.contains(phase) ||
        done < 0 ||
        done > files.length ||
        files.isEmpty ||
        hashes.length != files.length ||
        !hashes.every(_hash.hasMatch)) {
      throw _invalid;
    }
    final seen = <String>{};
    for (final draft in drafts) {
      final i = files.indexWhere((f) => f.path == draft.path);
      if (i < 0 ||
          !seen.add(draft.path) ||
          (draft.hash.isNotEmpty && hashes[i] != draft.hash)) {
        throw _invalid;
      }
    }
  }

  final String id, ledger, branch, request, phase;
  final int turn, generation, done;
  final DateTime createdAt, updatedAt;
  final List<AssistantAttachment> files;
  final List<IntakeDraft> drafts;
  final List<String> _hashes;
  final int _epoch;
  final String? _predecessor;

  /// Only a retained, order-only remainder can start a separate manual review.
  /// The original invoice-only instruction still applies to a mixed batch.
  bool get deferredOrders {
    final scope = IntakeRequest(request);
    return _predecessor != null &&
        scope.onlyInvoices &&
        !scope.previewOnly &&
        drafts.length == files.length &&
        drafts.every((d) => !d.isInvoice && d.error == null);
  }

  String get reviewRequest => deferredOrders ? '核对剩余订单' : request;

  String sha256At(int index) => _hashes[index];

  List<AssistantAttachment> recordedFiles([
    List<AssistantAttachment>? originals,
  ]) => [
    for (final (i, copy) in files.indexed)
      (originals?[i] ?? copy).recorded(sha256At(i)),
  ];

  /// In-memory outcome shared by every route observing the same worker.
  /// The manifest remains recoverable until its receipt has been reconciled.
  AssistantTask completed() => _next('completed', files.length, const []);

  // A handoff references a specific generation and its ordered contents.
  // Never derive a deletion path from another task's serialized data.
  String get _fingerprint => sha256
      .convert(
        utf8.encode(
          jsonEncode([ledger, branch, turn, id, generation, _hashes]),
        ),
      )
      .toString();

  AssistantTask _next(
    String phase,
    int done,
    List<IntakeDraft> drafts, {
    bool resume = false,
  }) => AssistantTask._(
    id: id,
    ledger: ledger,
    branch: branch,
    turn: turn,
    request: request,
    phase: phase,
    done: done,
    generation: generation + (resume ? 1 : 0),
    createdAt: createdAt,
    updatedAt: DateTime.now(),
    files: files,
    hashes: _hashes,
    drafts: drafts,
    epoch: _epoch,
    predecessor: _predecessor,
  );

  // File slots are local to this task. Never serialize absolute paths, prior
  // duplicate results, checked flags, model consent or a commit authorization.
  Map<String, dynamic> _json() => {
    'version': 1,
    if (_predecessor != null) 'predecessor': _predecessor,
    'id': id,
    'ledger': ledger,
    'branch': branch,
    'turn': turn,
    'request': request,
    'phase': phase,
    'generation': generation,
    'done': done,
    'created': createdAt.microsecondsSinceEpoch,
    'updated': updatedAt.microsecondsSinceEpoch,
    'files': [
      for (final (i, file) in files.indexed)
        {'name': file.name, 'sha256': _hashes[i]},
    ],
    'drafts': [
      for (final draft in drafts)
        draft.toJson()
          ..remove('path')
          ..remove('duplicates')
          ..remove('checked')
          ..['slot'] = files.indexWhere((file) => file.path == draft.path),
    ],
  };

  factory AssistantTask._decode(Map<String, dynamic> data, Directory dir) {
    final id = p.basename(dir.path);
    if (data['id'] != id || data['version'] != 1) throw _invalid;
    final files = <AssistantAttachment>[], hashes = <String>[];
    for (final item in data['files'] as List) {
      files.add(_copyPath(dir, files.length, item['name'] as String));
      hashes.add(item['sha256'] as String);
    }
    final drafts = <IntakeDraft>[];
    for (final item in data['drafts'] as List) {
      final i = item['slot'] as int;
      if (i < 0 || i >= files.length) throw _invalid;
      drafts.add(
        IntakeDraft.fromJson({
          ...item as Map<String, dynamic>,
          'path': files[i].path,
          'checked': false,
          'duplicates': const [],
        }),
      );
    }
    return AssistantTask._(
      id: id,
      ledger: data['ledger'],
      branch: data['branch'],
      turn: data['turn'],
      request: data['request'],
      phase: data['phase'],
      generation: data['generation'],
      done: data['done'],
      createdAt: DateTime.fromMicrosecondsSinceEpoch(data['created']),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(data['updated']),
      files: files,
      hashes: hashes,
      drafts: drafts,
      epoch: LedgerCoordinator.generation,
      predecessor: data['predecessor'] as String?,
    );
  }
}

AssistantAttachment _copyPath(Directory dir, int i, String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      RegExp(r'[/\\:\x00-\x1f]').hasMatch(name)) {
    throw _badFile;
  }
  final file = AssistantAttachment(p.join(dir.path, '$i', name));
  if (!file.supported) throw _badFile;
  return file;
}

Future<FileSystemEntityType> _type(String path) =>
    FileSystemEntity.type(path, followLinks: false);

/// One owner isolate executes batches. All TaskStore instances share its queue,
/// including background callbacks that can outlive a page or a previous attempt.
class TaskStore {
  TaskStore({Directory? directory}) : _support = directory;
  final Directory? _support;
  static Future<void> _tail = Future.value();

  Future<T> _run<T>(Future<T> Function(Directory root) action) {
    final result = _tail.then((_) async {
      try {
        final support = _support ?? await getApplicationSupportDirectory();
        final root = Directory(p.join(support.path, 'assistant_tasks'));
        if (await _type(root.path) == FileSystemEntityType.notFound) {
          await root.create(recursive: true);
        }
        if (await _type(root.path) != FileSystemEntityType.directory) {
          throw _unavailable;
        }
        return await action(root);
      } on FileSystemException {
        throw _unavailable;
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<AssistantTask> prepare({
    required String ledger,
    required String branch,
    required int turn,
    required String request,
    required List<AssistantAttachment> files,
  }) {
    final epoch = LedgerCoordinator.generation;
    final inputs = List<AssistantAttachment>.of(files);
    return _run(
      (root) => _create(
        root,
        ledger: ledger,
        branch: branch,
        turn: turn,
        request: request,
        files: inputs,
        epoch: epoch,
      ),
    );
  }

  Future<AssistantTask> _create(
    Directory root, {
    required String ledger,
    required String branch,
    required int turn,
    required String request,
    required List<AssistantAttachment> files,
    required int epoch,
    AssistantTask? from,
  }) async {
    final id = const Uuid().v4();
    final folder = Directory(p.join(root.path, id));
    final stage = Directory(p.join(root.path, '.prepare-$id'));
    final copies = <AssistantAttachment>[],
        hashes = <String>[],
        drafts = <IntakeDraft>[];
    if (await _type(folder.path) != FileSystemEntityType.notFound ||
        await _type(stage.path) != FileSystemEntityType.notFound) {
      throw _invalid;
    }
    await stage.create();
    try {
      for (final (i, input) in files.indexed) {
        final target = File(_copyPath(stage, i, input.name).path);
        final copy = _copyPath(folder, i, input.name);
        await target.parent.create();
        final digest = await _copy(input, target);
        if (from != null) {
          final slot = from.files.indexWhere((f) => f.path == input.path);
          if (slot < 0 || from._hashes[slot] != digest) throw _badFile;
          final draft = from.drafts
              .where((d) => d.path == input.path)
              .firstOrNull;
          if (draft != null) {
            drafts.add(
              draft.copyWith(
                path: copy.path,
                checked: false,
                duplicates: const [],
              ),
            );
          }
        }
        copies.add(copy);
        hashes.add(digest);
      }
      final now = DateTime.now();
      final task = AssistantTask._(
        id: id,
        ledger: ledger,
        branch: branch,
        turn: turn,
        request: request,
        phase: from == null ? 'preparing' : 'waiting',
        generation: 1,
        done: drafts.length,
        createdAt: now,
        predecessor: from?._fingerprint,
        updatedAt: now,
        files: copies,
        hashes: hashes,
        drafts: drafts,
        epoch: epoch,
      );
      await _save(stage, task);
      await stage.rename(folder.path);
      return task;
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  }

  // Stream with backpressure. Verify the flushed copy against the actual bytes
  // read, so a truncated or altered copy can never be published as a new task.
  Future<String> _copy(AssistantAttachment input, File target) async {
    final source = File(input.path);
    if (await _type(source.path) != FileSystemEntityType.file) throw _badFile;
    final output = await target.open(mode: FileMode.writeOnly);
    final Digest digest;
    try {
      digest = await sha256
          .bind(
            source.openRead().asyncMap((bytes) async {
              await output.writeFrom(bytes);
              return bytes;
            }),
          )
          .first;
      await output.flush();
    } finally {
      await output.close();
    }
    if (input.expectedHash != null && input.expectedHash != digest.toString() ||
        await intakeDigest(target.path) != digest.toString()) {
      throw _badFile;
    }
    return digest.toString();
  }

  Future<AssistantTask> _save(Directory folder, AssistantTask task) async {
    final temp = File(p.join(folder.path, '.manifest.tmp'));
    if (await _type(temp.path) == FileSystemEntityType.link) throw _invalid;
    await temp.writeAsString(jsonEncode(task._json()), flush: true);
    if (task._epoch != LedgerCoordinator.generation) throw _invalid;
    await temp.rename(p.join(folder.path, 'manifest.json'));
    return task;
  }

  Future<AssistantTask> _load(Directory folder) async {
    final file = File(p.join(folder.path, 'manifest.json'));
    if (await _type(folder.path) != FileSystemEntityType.directory ||
        await _type(file.path) != FileSystemEntityType.file) {
      throw _invalid;
    }
    try {
      return AssistantTask._decode(
        jsonDecode(await file.readAsString()),
        folder,
      );
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw _invalid;
    }
  }

  Future<AssistantTask> _current(Directory folder, AssistantTask task) async {
    final current = await _load(folder);
    if (task._epoch != LedgerCoordinator.generation ||
        current.generation != task.generation ||
        current.ledger != task.ledger ||
        current.branch != task.branch ||
        current.turn != task.turn ||
        current.files.length != task.files.length) {
      throw _invalid;
    }
    for (final (i, file) in task.files.indexed) {
      if (file.path != current.files[i].path ||
          task._hashes[i] != current._hashes[i]) {
        throw _invalid;
      }
    }
    return current;
  }

  Future<void> _verify(AssistantTask task) async {
    for (final (i, file) in task.files.indexed) {
      if (await _type(p.dirname(file.path)) != FileSystemEntityType.directory ||
          await _type(file.path) != FileSystemEntityType.file ||
          await intakeDigest(file.path) != task._hashes[i]) {
        throw _badFile;
      }
    }
  }

  Future<AssistantTask> update(
    AssistantTask task, {
    required String phase,
    required int done,
    List<IntakeDraft>? drafts,
  }) {
    final next = drafts == null ? null : List<IntakeDraft>.of(drafts);
    return _run((root) async {
      final folder = Directory(p.join(root.path, task.id));
      final current = await _current(folder, task);
      if ({'stopped', 'failed', 'completed'}.contains(current.phase) ||
          (current.phase == 'waiting' && _working.contains(phase))) {
        throw _invalid;
      }
      return _save(folder, current._next(phase, done, next ?? current.drafts));
    });
  }

  Future<AssistantTask> resume(AssistantTask task) => _run((root) async {
    final folder = Directory(p.join(root.path, task.id));
    final current = await _current(folder, task);
    if (current.phase == 'completed') throw _invalid;
    await _verify(current);
    return _save(
      folder,
      current._next('preparing', current.done, current.drafts, resume: true),
    );
  });

  /// Recovery never schedules work. The caller supplies the active ledger and
  /// the ids of workers it still owns, not ids recovered from notifications.
  Future<List<AssistantTask>> pending(
    String ledger, {
    Set<String> running = const {},
  }) {
    final epoch = LedgerCoordinator.generation;
    final active = Set<String>.of(running);
    return _run((root) async {
      if (ledger.trim().isEmpty || epoch != LedgerCoordinator.generation) {
        throw _invalid;
      }
      final result = <AssistantTask>[];
      final observed = <String, AssistantTask>{};
      await for (final folder in root.list(followLinks: false)) {
        if (folder is! Directory) continue;
        final id = p.basename(folder.path);
        if (_staging(id)) {
          await _discard(folder);
          continue;
        }
        if (!_uuid.hasMatch(id)) continue;
        try {
          var task = await _load(folder);
          if (epoch != LedgerCoordinator.generation) throw _invalid;
          if (task.ledger != ledger || task.phase == 'completed') {
            await _discard(folder);
            continue;
          }
          observed[task._fingerprint] = task;
          if (!active.contains(task.id)) {
            await _verify(task);
            if (_working.contains(task.phase)) {
              task = await _save(
                folder,
                task._next('stopped', task.done, task.drafts),
              );
            }
          }
          result.add(task);
        } on TaskStoreException {
          // Corrupt tasks cannot be used or auto-retried. Clear can remove them.
        } on FileSystemException {
          // A single unreadable batch must not hide other recoverable ones.
        }
      }
      if (epoch != LedgerCoordinator.generation) throw _invalid;
      // A process exit between publishing a retained batch and retiring the
      // original can leave both manifests. Only a verified copy supersedes it.
      final retired = <String>{};
      for (final task in result) {
        final prior = observed[task._predecessor];
        if (prior == null ||
            task.id == prior.id ||
            active.contains(prior.id) ||
            active.contains(task.id) ||
            task.branch != prior.branch ||
            task.turn != prior.turn ||
            !task._hashes.every(prior._hashes.contains)) {
          continue;
        }
        if (epoch != LedgerCoordinator.generation) throw _invalid;
        retired.add(prior.id);
        await _discard(Directory(p.join(root.path, prior.id)));
      }
      result.removeWhere((task) => retired.contains(task.id));
      return result..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    });
  }

  /// After a partial save, publish a new batch before dropping the old one.
  /// Files already consumed by the manual form may no longer be present.
  Future<AssistantTask?> retain(
    AssistantTask task,
    Set<String> remainingPaths,
  ) {
    final paths = Set<String>.of(remainingPaths);
    return _run((root) async {
      final folder = Directory(p.join(root.path, task.id));
      final current = await _current(folder, task);
      final kept = current.files
          .where((file) => paths.contains(file.path))
          .toList();
      if (kept.length != paths.length || current.phase == 'completed') {
        throw _invalid;
      }
      for (final file in kept) {
        if (await _type(p.dirname(file.path)) !=
            FileSystemEntityType.directory) {
          throw _badFile;
        }
      }
      final replacement = kept.isEmpty
          ? null
          : await _create(
              root,
              ledger: current.ledger,
              branch: current.branch,
              turn: current.turn,
              request: current.request,
              files: kept,
              epoch: current._epoch,
              from: current,
            );
      await _discard(folder);
      return replacement;
    });
  }

  Future<void> remove(AssistantTask task) => _run((root) async {
    final folder = Directory(p.join(root.path, task.id));
    if (await _type(folder.path) == FileSystemEntityType.notFound) return;
    await _current(folder, task);
    await _discard(folder);
  });

  bool _staging(String name) =>
      name.startsWith('.prepare-') && _uuid.hasMatch(name.substring(9));

  Future<void> _discard(Directory folder) async {
    if (await _type(folder.path) == FileSystemEntityType.directory) {
      await folder.delete(recursive: true);
    }
  }

  Future<void> clear() => _run((root) async {
    await for (final folder in root.list(followLinks: false)) {
      if (folder is! Directory) continue;
      final name = p.basename(folder.path);
      if (_uuid.hasMatch(name) || _staging(name)) await _discard(folder);
    }
  });
}
