import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'models.dart';

enum SyncState { localOnly, syncing, synced, offline }

/// Offline-first store: everything lives in a local JSON file and is
/// pushed to / pulled from Supabase in the background when signed in.
class AppStore extends ChangeNotifier {
  AppStore._();
  @visibleForTesting
  AppStore.forTesting();
  static final AppStore I = AppStore._();

  late Directory _root;
  late Directory _dir;
  bool _loaded = false;
  int _scopeGeneration = 0;
  int get scopeGeneration => _scopeGeneration;
  late Directory mediaDir;
  File get _file => File('${_dir.path}/injaz_data.json');

  final List<Task> _tasks = [];
  final List<Idea> _ideas = [];
  bool offlineChosen = false; // user chose to use the app without an account
  String name = '';
  String bio = '';
  String? _taskCursor;
  String? _ideaCursor;
  final Set<String> _uploaded = {};
  String? _ownerId; // user whose data is in the local cache

  SyncState syncState = SyncState.localOnly;
  DateTime? lastSync;
  Timer? _debounce;
  Timer? _ticker;
  bool _syncing = false;
  bool _again = false;

  bool supabaseReady = false;
  SupabaseClient? get _db => cloudSyncEnabled && supabaseReady ? Supabase.instance.client : null;
  User? get _sessionUser => _db?.auth.currentUser;
  User? get user => _sessionUser?.id == _ownerId ? _sessionUser : null;
  bool get signedIn => user != null;

  // ── Load / save ───────────────────────────────────────────────
  Future<void> load({Directory? documentsDirectory}) async {
    _root = documentsDirectory ?? await getApplicationDocumentsDirectory();
    _root.createSync(recursive: true);
    _migrateLegacy();
    _activateScope(_sessionUser?.id);
  }

  Directory _scopeDir(String? ownerId) {
    if (ownerId != null && !RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(ownerId)) {
      throw StateError('Invalid account identifier');
    }
    return Directory('${_root.path}/profiles/${ownerId == null ? "guest" : "account_$ownerId"}');
  }

  /// Import only a pre-account guest cache. The defective legacy account
  /// switch reused and re-tagged a single cache, so a non-null legacy owner
  /// is not enough to prove every record belongs to that account. Preserve
  /// such data untouched for owner-guided recovery, never re-upload it.
  void _migrateLegacy() {
    final old = File('${_root.path}/injaz_data.json');
    if (!old.existsSync()) return;
    try {
      final json = jsonDecode(old.readAsStringSync()) as Map<String, dynamic>;
      if (!json.containsKey('owner') || json['owner'] != null) return;
      final dest = _scopeDir(null);
      dest.createSync(recursive: true);
      final target = File('${dest.path}/injaz_data.json');
      if (target.existsSync()) return;
      final legacyMedia = Directory('${_root.path}/media');
      final destMedia = Directory('${dest.path}/media');
      if (legacyMedia.existsSync()) {
        if (destMedia.existsSync()) {
          // Preserve both until manually recovered; never merge unknown files.
          return;
        }
        legacyMedia.renameSync(destMedia.path);
      }
      old.renameSync(target.path);
    } catch (_) {
      debugPrint('Legacy cache could not be migrated; preserved on device.');
    }
  }

  void _clearMemory() {
    _tasks.clear();
    _ideas.clear();
    _uploaded.clear();
    offlineChosen = false;
    name = '';
    bio = '';
    _taskCursor = null;
    _ideaCursor = null;
    lastSync = null;
    syncState = SyncState.localOnly;
  }

  void _activateScope(String? ownerId) {
    if (_loaded && _ownerId == ownerId) return;
    _debounce?.cancel();
    _clearMemory();
    _scopeGeneration++;
    _ownerId = ownerId;
    _dir = _scopeDir(ownerId);
    mediaDir = Directory('${_dir.path}/media');
    mediaDir.createSync(recursive: true);
    _loaded = true;
    try {
      if (_file.existsSync()) {
        final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
        // Directory and saved metadata are both required to match.
        if (j['owner'] != ownerId) return;
        _tasks.addAll(((j['tasks'] ?? []) as List)
            .map((e) => Task.fromJson(Map<String, dynamic>.from(e as Map))));
        _ideas.addAll(((j['ideas'] ?? []) as List)
            .map((e) => Idea.fromJson(Map<String, dynamic>.from(e as Map))));
        offlineChosen = j['offline_chosen'] == true;
        name = (j['name'] ?? '') as String;
        bio = (j['bio'] ?? '') as String;
        _taskCursor = j['task_cursor'] as String?;
        _ideaCursor = j['idea_cursor'] as String?;
        _uploaded.addAll(((j['uploaded'] ?? []) as List).map((e) => e as String));
        final ls = j['last_sync'] as String?;
        lastSync = ls == null ? null : DateTime.tryParse(ls);
      }
    } catch (_) {
      _clearMemory();
      debugPrint('Local cache could not be loaded.');
    }
  }

  @visibleForTesting
  void activateScopeForTest(String? ownerId) => _activateScope(ownerId);

  /// Persist synchronously before returning from a mutation, so a late
  /// account transition cannot write the previous owner's data to a new path.
  void _save() {
    try {
      final data = jsonEncode({
        'tasks': _tasks.map((t) => t.toJson()).toList(),
        'ideas': _ideas.map((i) => i.toJson()).toList(),
        'offline_chosen': offlineChosen,
        'name': name,
        'bio': bio,
        'task_cursor': _taskCursor,
        'idea_cursor': _ideaCursor,
        'owner': _ownerId,
        'uploaded': _uploaded.toList(),
        'last_sync': lastSync?.toIso8601String(),
      });
      final tmp = File('${_file.path}.tmp');
      tmp.writeAsStringSync(data, flush: true);
      tmp.renameSync(_file.path);
    } catch (_) {
      debugPrint('Local save failed.');
    }
  }

  /// Removes guest tasks, ideas, profile, photos and recordings on this
  /// device. It is never presented as account/cloud deletion.
  void eraseGuestData() {
    if (_ownerId != null || signedIn) throw StateError('Guest data only');
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
    mediaDir.createSync(recursive: true);
    _clearMemory();
    offlineChosen = true;
    _scopeGeneration++;
    _changed(sync: false);
  }

  void _changed({bool sync = true}) {
    notifyListeners();
    _save();
    if (sync) scheduleSync();
  }

  void useOffline() {
    offlineChosen = true;
    _changed(sync: false);
  }

  String get displayName {
    if (name.isNotEmpty) return name;
    final meta = user?.userMetadata;
    final n = (meta?['full_name'] ?? meta?['name'] ?? '') as String;
    return n.isNotEmpty ? n.split(' ').first : '';
  }

  String? get avatarUrl => user?.userMetadata?['avatar_url'] as String?;

  void setProfile(String n, String b) {
    name = n;
    bio = b;
    _changed(sync: false);
  }

  // ── Tasks ─────────────────────────────────────────────────────
  List<Task> get tasks => _tasks.where((t) => !t.deleted).toList();

  static int _prio(String p) => const {'urgent': 0, 'high': 1, 'medium': 2, 'low': 3}[p] ?? 2;

  static int _taskOrder(Task a, Task b) {
    final p = _prio(a.priority).compareTo(_prio(b.priority));
    if (p != 0) return p;
    final ta = a.dueTime.isEmpty ? '99' : a.dueTime;
    final tb = b.dueTime.isEmpty ? '99' : b.dueTime;
    final t = ta.compareTo(tb);
    return t != 0 ? t : b.createdAt.compareTo(a.createdAt);
  }

  List<Task> get todayTasks {
    final k = todayKey();
    return tasks.where((t) => t.dateAssigned == k).toList()..sort(_taskOrder);
  }

  List<Task> get pastUnfinished {
    final k = todayKey();
    return tasks.where((t) => t.dateAssigned.compareTo(k) < 0 && !t.isDone).toList()
      ..sort((a, b) => b.dateAssigned.compareTo(a.dateAssigned));
  }

  List<Task> get allTasks => tasks
    ..sort((a, b) {
      final d = b.dateAssigned.compareTo(a.dateAssigned);
      return d != 0 ? d : _taskOrder(a, b);
    });

  void _touch(Task t) {
    t.updatedAt = DateTime.now().toUtc();
    t.dirty = true;
  }

  void addTask(Task t) {
    _tasks.add(t);
    _changed();
  }

  void updateTask(Task t) {
    _touch(t);
    _changed();
  }

  void setStatus(Task t, String status) {
    t.status = status;
    t.completedAt = status == 'completed' ? DateTime.now().toUtc() : null;
    updateTask(t);
  }

  void cycleStatus(Task t) {
    const next = {'pending': 'in_progress', 'in_progress': 'completed', 'completed': 'pending'};
    setStatus(t, next[t.status] ?? 'pending');
  }

  void moveToToday(Task t) {
    t.dateAssigned = todayKey();
    updateTask(t);
  }

  void deleteTask(Task t) {
    t.deleted = true;
    updateTask(t);
  }

  void restoreTask(Task t) {
    t.deleted = false;
    updateTask(t);
  }

  // ── Ideas ─────────────────────────────────────────────────────
  List<Idea> get ideas => _ideas.where((i) => !i.deleted).toList()
    ..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });

  Idea? ideaById(String id) {
    for (final i in _ideas) {
      if (i.id == id && !i.deleted) return i;
    }
    return null;
  }

  void addIdea(Idea i) {
    _ideas.add(i);
    _changed();
  }

  void updateIdea(Idea i) {
    i.updatedAt = DateTime.now().toUtc();
    i.dirty = true;
    _changed();
  }

  void deleteIdea(Idea i) {
    i.deleted = true;
    updateIdea(i);
  }

  void restoreIdea(Idea i) {
    i.deleted = false;
    updateIdea(i);
  }

  File mediaFile(String name) {
    if (name.isEmpty || name == '.' || name == '..' ||
        name.contains('/') || name.contains('\\')) {
      throw ArgumentError('Invalid media name');
    }
    return File('${mediaDir.path}/$name');
  }

  /// Returns the local file for a media name, downloading it if needed.
  Future<File?> ensureMedia(String name) async {
    final f = mediaFile(name);
    if (f.existsSync()) return f;
    final db = _db;
    final u = user;
    final generation = scopeGeneration;
    if (db == null || u == null) return null;
    try {
      final bytes = await db.storage.from(mediaBucket).download('${u.id}/$name');
      if (!_current(u.id, generation)) return null;
      f.writeAsBytesSync(bytes, flush: true);
      _uploaded.add(name);
      return f;
    } catch (_) {
      return null;
    }
  }

  // ── Auth ──────────────────────────────────────────────────────
  static const authRedirect = 'com.thanoon.injaz://login-callback';

  /// Opens Google sign-in in the browser; the app returns via [authRedirect]
  /// and the auth listener below picks up the session.
  Future<void> signInWithGoogle() async {
    if (_db == null) throw StateError('Cloud sync unavailable');
    await _db!.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: authRedirect,
      authScreenLaunchMode: LaunchMode.externalApplication,
      queryParams: const {'prompt': 'select_account'},
    );
  }

  Future<void> signOut() async {
    await _db?.auth.signOut();
    _activateScope(null);
    notifyListeners();
  }

  bool _current(String uid, int generation) =>
      _ownerId == uid && _sessionUser?.id == uid && scopeGeneration == generation;

  // ── Sync ──────────────────────────────────────────────────────
  void startAutoSync() {
    if (_db == null) return;
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 45), (_) => syncNow());
    _db?.auth.onAuthStateChange.listen((_) {
      _activateScope(_sessionUser?.id);
      notifyListeners();
      syncNow();
    });
    syncNow();
  }

  void scheduleSync() {
    if (!signedIn) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), syncNow);
  }

  Future<void> syncNow() async {
    if (!signedIn) {
      if (syncState != SyncState.localOnly) {
        syncState = SyncState.localOnly;
        notifyListeners();
      }
      return;
    }
    if (_syncing) {
      _again = true;
      return;
    }
    final uid = user!.id;
    final generation = scopeGeneration;
    _syncing = true;
    syncState = SyncState.syncing;
    notifyListeners();
    try {
      await _pushTasks(uid, generation);
      await _pushIdeas(uid, generation);
      await _pullTasks(uid, generation);
      await _pullIdeas(uid, generation);
      if (_current(uid, generation)) {
        lastSync = DateTime.now();
        syncState = SyncState.synced;
      }
    } catch (_) {
      if (_current(uid, generation)) {
        debugPrint('Sync failed');
        syncState = SyncState.offline;
      }
    } finally {
      _syncing = false;
      notifyListeners();
      if (_current(uid, generation)) _save();
    }
    if (_again) {
      _again = false;
      scheduleSync();
    }
  }

  Future<void> _pushTasks(String uid, int generation) async {
    if (!_current(uid, generation)) return;
    final dirty = _tasks.where((t) => t.dirty).toList();
    if (dirty.isEmpty) return;
    final stamps = {for (final t in dirty) t.id: t.updatedAt};
    await _db!
        .from('injaz_tasks')
        .upsert(dirty.map((t) => {...t.toRemote(), 'user_id': uid}).toList());
    if (!_current(uid, generation)) return;
    for (final t in dirty) {
      if (t.updatedAt == stamps[t.id]) t.dirty = false;
    }
    _tasks.removeWhere((t) => t.deleted && !t.dirty);
  }

  Future<void> _pushIdeas(String uid, int generation) async {
    if (!_current(uid, generation)) return;
    final dirty = _ideas.where((i) => i.dirty).toList();
    if (dirty.isEmpty) return;
    final bucket = _db!.storage.from(mediaBucket);
    for (final i in dirty.where((i) => !i.deleted)) {
      for (final n in [...i.images, if (i.voice.isNotEmpty) i.voice]) {
        if (!_current(uid, generation)) return;
        if (_uploaded.contains(n)) continue;
        final f = mediaFile(n);
        if (!f.existsSync()) continue;
        await bucket.upload('$uid/$n', f, fileOptions: const FileOptions(upsert: true));
        if (!_current(uid, generation)) return;
        _uploaded.add(n);
      }
    }
    if (!_current(uid, generation)) return;
    final stamps = {for (final i in dirty) i.id: i.updatedAt};
    await _db!.from('fikra_ideas').upsert(dirty.map((i) => {...i.toRemote(uid), 'user_id': uid}).toList());
    if (!_current(uid, generation)) return;
    for (final i in dirty) {
      if (i.updatedAt == stamps[i.id]) i.dirty = false;
    }
    _ideas.removeWhere((i) => i.deleted && !i.dirty);
  }

  Future<List<Map<String, dynamic>>> _pull(String table, String? cursor, String uid) async {
    var q = _db!.from(table).select().eq('user_id', uid);
    if (cursor != null) q = q.gt('synced_at', cursor);
    final rows = await q.order('synced_at').limit(1000);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> _pullTasks(String uid, int generation) async {
    if (!_current(uid, generation)) return;
    List<Map<String, dynamic>> rows;
    do {
    rows = await _pull('injaz_tasks', _taskCursor, uid);
    if (!_current(uid, generation)) return;
    for (final r in rows) {
      final remote = Task.fromJson({...r, 'dirty': false});
      final idx = _tasks.indexWhere((t) => t.id == remote.id);
      if (idx < 0) {
        if (!remote.deleted) _tasks.add(remote);
      } else {
        final local = _tasks[idx];
        if (local.dirty && local.updatedAt.isAfter(remote.updatedAt)) continue;
        if (remote.deleted) {
          _tasks.removeAt(idx);
        } else {
          _tasks[idx] = remote;
        }
      }
      _taskCursor = r['synced_at'] as String;
    }
    } while (rows.length == 1000);
  }

  Future<void> _pullIdeas(String uid, int generation) async {
    if (!_current(uid, generation)) return;
    List<Map<String, dynamic>> rows;
    do {
    rows = await _pull('fikra_ideas', _ideaCursor, uid);
    if (!_current(uid, generation)) return;
    for (final r in rows) {
      final remote = Idea.fromRemote(r);
      final idx = _ideas.indexWhere((i) => i.id == remote.id);
      if (idx < 0) {
        if (!remote.deleted) _ideas.add(remote);
      } else {
        final local = _ideas[idx];
        if (local.dirty && local.updatedAt.isAfter(remote.updatedAt)) continue;
        if (remote.deleted) {
          _ideas.removeAt(idx);
        } else {
          _ideas[idx] = remote;
        }
      }
      for (final n in [...remote.images, if (remote.voice.isNotEmpty) remote.voice]) {
        _uploaded.add(n);
      }
      _ideaCursor = r['synced_at'] as String;
    }
    } while (rows.length == 1000);
  }

  int get pendingChanges =>
      _tasks.where((t) => t.dirty).length + _ideas.where((i) => i.dirty).length;
}
