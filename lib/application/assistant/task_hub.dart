import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../data/services/ledger_coordinator.dart';
import 'assistant_attachment.dart';
import 'intake.dart';
import 'intake_reader.dart';
import 'intake_request.dart';
import 'journal.dart';
import 'progress_bridge.dart';
import 'task_store.dart';

class _Work {
  _Work(this.task, this.autoSave, this.onSaved);
  final bool autoSave;
  final ValueChanged<AutoReceipt>? onSaved;
  AssistantTask task;
  int seq = 0;
  bool stopped = false;
  final result = Completer<AssistantTask>();
}

class _ChatWork {
  _ChatWork(this.stop);
  final VoidCallback stop;
  int sequence = 1;
  String phase = 'chat';
}

/// Owns execution outside routes. The notification is a view of this state;
/// it never carries source files, account identifiers or booking authority.
class TaskHub extends ChangeNotifier {
  TaskHub({
    TaskStore? store,
    ProgressBridge? bridge,
    IntakeReader? reader,
    AssistantJournal? journal,
  }) : _store = store ?? TaskStore(),
       _bridge = bridge ?? ProgressBridge.instance,
       _reader = reader ?? IntakeReader(),
       _journal = journal ?? AssistantJournal() {
    LedgerCoordinator.restored.addListener(_restore);
  }
  static final instance = TaskHub();
  final TaskStore _store;
  final AssistantJournal _journal;
  final IntakeReader _reader;
  final ProgressBridge _bridge;
  final _queue = <_Work>[];
  final _chats = <String, _ChatWork>{};
  final _tasks = <String, AssistantTask>{};
  List<LinkBatch> _links = const [];
  List<LinkBatch> get links => _links;
  bool _busy = false;
  int _epoch = 0, _refresh = 0;
  String? _open;
  String? get openedId => _open;
  bool _allowed = false;
  bool get enabled => _allowed;
  int _permissionRevision = 0;
  Future<void>? _firstChatPermission;
  bool _autoSave = false;
  bool get autoSave => _autoSave;
  int _settingGeneration = 0;

  Future<void> refreshSettings() async {
    final epoch = _epoch, ticket = ++_settingGeneration;
    var allowed = false;
    try {
      allowed = await _journal.autoSaveEnabled();
    } catch (_) {
      /* Leave automatic entry disabled while unavailable. */
    }
    if (epoch == _epoch &&
        ticket == _settingGeneration &&
        allowed != _autoSave) {
      _autoSave = allowed;
      notifyListeners();
    }
  }

  List<AssistantTask> get pending => List.unmodifiable(
    _tasks.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
  );
  bool isRunning(String id) => _queue.any((w) => w.task.id == id);
  // A manual unlink may make a suspended reminder visible again.
  void _checkLinks() {
    unawaited(refreshLinks());
  }

  int _linkRefresh = 0;
  Future<void> refreshLinks() async {
    if (_linkRefresh == 0) LedgerCoordinator.changed.addListener(_checkLinks);
    final epoch = _epoch, ticket = ++_linkRefresh;
    try {
      final links = await _journal.pendingLinks();
      if (epoch != _epoch || ticket != _linkRefresh) return;
      for (final old in _links) {
        if (!links.any((item) => item.id == old.id)) {
          unawaited(_bridge.dismiss(old.id, 1));
        }
      }
      _links = List.unmodifiable(links);
      notifyListeners();
    } catch (_) {
      /* Re-read when the ledger is available. */
    }
  }

  void consumeOpen() => _open = null;
  void stop(String id) {
    final work = _queue.where((w) => w.task.id == id).firstOrNull;
    if (work != null) {
      work.stopped = true;
      notifyListeners();
    }
    _chats[id]?.stop();
  }

  @override
  void dispose() {
    LedgerCoordinator.restored.removeListener(_restore);
    LedgerCoordinator.changed.removeListener(_checkLinks);
    _linkRefresh++;
    _settingGeneration++;
    _permissionRevision++;
    super.dispose();
  }

  Future<void> initialize(VoidCallback navigate) async {
    await refreshNotificationPermission();
    await refreshSettings();
    await refresh();
    await _bridge.listen((id, generation, action) {
      final task = _tasks[id];
      if (task?.generation != generation &&
          !(generation == 1 &&
              action == 'open' &&
              links.any((e) => e.id == id)) &&
          !(_chats.containsKey(id) && generation == 1)) {
        return;
      }
      if (action == 'stop') {
        stop(id);
        return;
      }
      if (action == 'open') {
        _open = id;
        notifyListeners();
        navigate();
      }
    });
  }

  /// Initialization and app resume only observe Android's current state.
  Future<void> refreshNotificationPermission() => _checkPermission();

  Future<void> _checkPermission({bool request = false}) async {
    final revision = ++_permissionRevision;
    final allowed = await _bridge.permission(request: request);
    if (revision != _permissionRevision || _allowed == allowed) return;
    _allowed = allowed;
    notifyListeners();
  }

  /// The first send is the only opportunity to show the Android prompt.
  /// Remember it independently of the ledger and the user's system settings.
  Future<void> _prepareChatNotifications() async {
    const key = 'assistant.notificationPermissionHandled';
    try {
      final prefs = await SharedPreferences.getInstance();
      final first = prefs.getBool(key) != true;
      if (first) await prefs.setBool(key, true);
      await refreshNotificationPermission();
      if (first && !enabled && _chats.isNotEmpty) {
        await _checkPermission(request: true);
      }
    } catch (_) {
      // Permission UI and local preferences must not prevent sending.
    }
  }

  void _restore() {
    _epoch++;
    _refresh++;
    for (final w in _queue) {
      w.stopped = true;
    }
    for (final work in [..._chats.values]) {
      work.stop();
    }
    _tasks.clear();
    _autoSave = false;
    _links = const [];
    _chats.clear();
    _open = null;
    unawaited(_clear());
    notifyListeners();
  }

  Future<void> _clear() async {
    try {
      await Future.wait([_store.clear(), _bridge.clear()]);
    } catch (_) {
      /* Recheck on refresh. */
    }
  }

  void _remember(AssistantTask task) {
    _refresh++;
    _tasks[task.id] = task;
    notifyListeners();
  }

  Future<void> refresh() async {
    await refreshLinks();
    final token = ++_refresh;
    try {
      final ledger = (await _journal.snapshot()).ledger;
      if (token != _refresh) return;
      final pending = await _store.pending(
        ledger,
        running: {for (final w in _queue) w.task.id},
      );
      if (token != _refresh) return;
      final committed = <String, List<String>>{};
      if (pending.isNotEmpty) {
        for (final entry in await _journal.history()) {
          final digest = entry.hash;
          if (digest != null) (committed[entry.batch] ??= []).add(digest);
        }
      }
      if (token != _refresh) return;
      _tasks.removeWhere((key, _) => !isRunning(key));
      for (final task in pending) {
        if (isRunning(task.id)) continue;
        if (committed[task.id] case final hashes?) {
          // A crash between committing a subset and rotating the manifest
          // must not discard unprocessed or duplicate attachments.
          final left = task.files.map((file) => file.path).toSet();
          for (final (index, file) in task.files.indexed) {
            if (hashes.remove(task.sha256At(index))) left.remove(file.path);
          }
          final next = await _store.retain(task, left);
          if (token != _refresh) return;
          await _bridge.dismiss(task.id, task.generation);
          if (next != null) _tasks[next.id] = next;
        } else {
          _tasks[task.id] = task;
        }
      }
      notifyListeners();
    } catch (_) {
      /* Storage unavailability must not disable the manual ledger. */
    }
  }

  Future<void> _drop(AssistantTask task) async {
    try {
      await _bridge.dismiss(task.id, task.generation);
      await _store.remove(task);
    } catch (_) {
      /* Retry reconciliation after restart. */
    }
  }

  Future<void> remove(AssistantTask task) async {
    if (isRunning(task.id) || _tasks[task.id]?.generation != task.generation) {
      return;
    }
    await _store.remove(task);
    await _bridge.dismiss(task.id, task.generation);
    _tasks.remove(task.id);
    _refresh++;
    notifyListeners();
  }

  Future<String> startChat(VoidCallback stop) async {
    final id = const Uuid().v4();
    _chats[id] = _ChatWork(stop);
    await (_firstChatPermission ??= _prepareChatNotifications());
    if (enabled && _chats.containsKey(id)) {
      try {
        await _bridge.publish(
          id: id,
          generation: 1,
          sequence: 1,
          phase: 'chat',
          done: 0,
          total: 0,
        );
      } catch (_) {
        _chats.remove(id);
        rethrow;
      }
    }
    return id;
  }

  /// Use live progress only while the device is actually reading files.
  Future<void> attachmentProgress(String id, int done, int total) async {
    final work = _chats[id];
    if (!enabled || work == null || total == 0) return;
    final reading = done < total;
    work.phase = reading ? 'reading' : 'chat';
    try {
      await _bridge.publish(
        id: id,
        generation: 1,
        sequence: ++work.sequence,
        phase: work.phase,
        done: reading ? done : 0,
        total: reading ? total : 0,
        fileWork: reading,
        promote: reading && total > 1,
      );
    } catch (_) {
      // A rejected system notification must not interrupt the turn.
    }
  }

  /// Only the generic activity crosses the system boundary. No plan labels,
  /// file names, message text or tool arguments are part of this API.
  Future<void> chatPhase(String id, {required bool checking}) async {
    final work = _chats[id];
    final phase = checking ? 'checking' : 'chat';
    if (!enabled || work == null || work.phase == phase) return;
    work.phase = phase;
    try {
      await _bridge.publish(
        id: id,
        generation: 1,
        sequence: ++work.sequence,
        phase: phase,
        done: 0,
        total: 0,
      );
    } catch (_) {
      // Only the notification is optional.
    }
  }

  Future<void> endChat(
    String id, {
    required bool stopped,
    required bool failed,
  }) async {
    if (_chats.remove(id) == null) return;
    await _bridge.dismiss(id, 1);
  }

  Future<AssistantTask> submit({
    required List<AssistantAttachment> files,
    required String branch,
    required int turn,
    required String request,
    AssistantTask? resume,
    bool allowAutoSave = true,
    required ValueChanged<AssistantTask> onReady,
    ValueChanged<AutoReceipt>? onSaved,
  }) async {
    final epoch = _epoch;
    if (resume != null) {
      final w = _queue.where((w) => w.task.id == resume.id).firstOrNull;
      if (w != null) {
        onReady(w.task);
        return w.result.future;
      }
    }
    final ledger = (await _journal.snapshot()).ledger;
    if (epoch != _epoch || resume != null && resume.ledger != ledger) {
      throw const JournalConflict('账本已还原。');
    }
    var autoSave = false;
    if (resume == null &&
        allowAutoSave &&
        _autoSave &&
        permitsAutoSave(request)) {
      try {
        autoSave = await _journal.autoSaveEnabled();
      } catch (_) {
        /* Fallback to preview. */
      }
    }
    if (epoch != _epoch) throw const JournalConflict('账本已还原。');
    final task = resume == null
        ? await _store.prepare(
            ledger: ledger,
            branch: branch,
            turn: turn,
            request: request,
            files: files,
          )
        : await _store.resume(resume);
    if (epoch != _epoch) {
      await _drop(task);
      throw const JournalConflict('账本已还原。');
    }
    final work = _Work(task, autoSave, onSaved);
    _queue.add(work);
    _remember(task);
    onReady(task);
    unawaited(_process());
    return work.result.future;
  }

  Future<void> _process() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_queue.isNotEmpty) {
        final w = _queue.first;
        final epoch = _epoch;
        final rows = <IntakeDraft>[];
        Future<void> progress(String phase, int n) async {
          if (_epoch != epoch || !_tasks.containsKey(w.task.id)) return;
          final saved = {
            for (final d in w.task.drafts) d.path: d,
            for (final d in rows) d.path: d,
          };
          final t = await _store.update(
            w.task,
            phase: phase,
            done: n,
            drafts: [
              for (final f in w.task.files)
                if (saved.containsKey(f.path)) saved[f.path]!,
            ],
          );
          if (_epoch != epoch) return;
          w.task = t;
          _remember(t);
          if (enabled) {
            await _bridge.publish(
              id: t.id,
              generation: t.generation,
              sequence: ++w.seq,
              phase: phase == 'waiting' && IntakeRequest(t.request).previewOnly
                  ? 'completed'
                  : phase,
              done: n,
              total: t.files.length,
              fileWork:
                  phase == 'reading' ||
                  phase == 'checking' ||
                  phase == 'preparing',
              promote:
                  t.files.length > 1 &&
                  (phase == 'reading' || phase == 'checking'),
            );
          }
        }

        try {
          final source = w.task;
          final prior = {for (final d in source.drafts) d.path: d};
          for (final file in source.files) {
            if (w.stopped) break;
            await progress('reading', rows.length);
            if (w.stopped) break;
            final old = prior[file.path];
            final draft =
                old != null &&
                    (old.error == null ||
                        old.originalReadable == false && old.hash.isNotEmpty)
                ? old
                : await _reader.read(file);
            if (w.stopped) break;
            rows.add(draft);
          }
          if (!w.stopped) {
            await progress('checking', rows.length);
            if (!w.stopped) {
              final checked = await _reader.check(
                rows,
                stopped: () => w.stopped,
              );
              if (!w.stopped && !identical(rows, checked)) {
                rows
                  ..clear()
                  ..addAll(checked);
              }
            }
          }
          if (!w.stopped && w.autoSave) {
            AutoReceipt? receipt;
            try {
              receipt = await _journal.saveLocal(
                ledger: source.ledger,
                branch: source.branch,
                turn: source.turn,
                batch: source.id,
                request: source.request,
                drafts: rows,
                cancelled: () => w.stopped || _epoch != epoch,
              );
            } on JournalConflict {
              // Revoked consent or a new conflict always returns to review.
            }
            if (receipt != null) {
              await _complete(w, receipt, epoch);
              continue;
            }
          }
          await progress(w.stopped ? 'stopped' : 'waiting', rows.length);
        } catch (_) {
          try {
            await progress('failed', rows.length);
          } catch (_) {
            await _bridge.dismiss(w.task.id, w.task.generation);
          }
        } finally {
          _queue.remove(w);
          w.result.complete(w.task);
          notifyListeners();
        }
      }
    } finally {
      _busy = false;
    }
  }

  // No post-commit failure may re-enable submission of this batch.
  Future<void> _complete(_Work work, AutoReceipt receipt, int epoch) async {
    final task = work.task;
    if (_epoch != epoch) return;
    final remaining = task.files.map((f) => f.path).toSet()
      ..removeAll(receipt.consumed);
    _tasks.remove(task.id);
    work.task = task.completed();
    _refresh++;
    try {
      work.onSaved?.call(receipt);
    } catch (_) {
      /* The receipt remains available in history. */
    }
    try {
      final next = await _store.retain(task, remaining);
      if (_epoch != epoch) return;
      if (next != null) _remember(next);
      await refreshLinks();
      if (!enabled || epoch != _epoch) return;
      if (receipt.review) {
        await _bridge.publish(
          id: task.id,
          generation: task.generation,
          sequence: ++work.seq,
          phase: 'waiting',
          done: task.files.length,
          total: task.files.length,
        );
      } else {
        await _bridge.dismiss(task.id, task.generation);
      }
      if (next != null && enabled && epoch == _epoch) {
        await _bridge.publish(
          id: next.id,
          generation: next.generation,
          sequence: 1,
          phase: 'waiting',
          done: next.files.length,
          total: next.files.length,
        );
      }
    } catch (_) {
      // The authoritative receipt will reconcile any leftover files on refresh.
      await _bridge.dismiss(task.id, task.generation);
    }
  }

  Future<void> finish(AssistantTask task, Set<String> remainingPaths) async {
    final epoch = _epoch;
    if (isRunning(task.id) || _tasks[task.id]?.generation != task.generation) {
      return;
    }
    final next = await _store.retain(task, remainingPaths);
    if (epoch != _epoch) return;
    _tasks.remove(task.id);
    _refresh++;
    if (next != null) _tasks[next.id] = next;
    notifyListeners();
    await _bridge.dismiss(task.id, task.generation);
  }

  Future<void> edit(AssistantTask task, List<IntakeDraft> drafts) async {
    if (drafts.isEmpty ||
        _tasks[task.id]?.generation != task.generation ||
        isRunning(task.id)) {
      return;
    }
    final epoch = _epoch;
    final updated = await _store.update(
      task,
      phase: 'waiting',
      done: drafts.length,
      drafts: drafts,
    );
    if (_epoch == epoch && _tasks[task.id]?.generation == task.generation) {
      _remember(updated);
    }
  }
}
