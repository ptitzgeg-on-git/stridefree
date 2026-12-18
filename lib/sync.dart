// Optional sync of profiles, history and programs with a plain WebDAV folder at
// home (e.g. `rclone serve webdav` on a NAS). Off unless the app is built with
// SYNC_URL, SYNC_USER and SYNC_KEY (see README).
//
// The phone always keeps its own full copy: the server only holds one JSON file
// per person plus programs.json. Every sync reads, merges and writes back, so a
// missed or overlapping sync repairs itself the next time.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:xml/xml.dart';

import 'diagnostics.dart';
import 'models.dart';
import 'state.dart';

abstract class SyncRemote {
  Future<List<String>> list();

  /// null if the file doesn't exist.
  Future<String?> read(String name);
  Future<void> write(String name, String body);
}

class WebDavRemote implements SyncRemote {
  final Uri base;
  final String _auth;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);

  WebDavRemote(String url, String user, String key)
    : base = Uri.parse(url.endsWith('/') ? url : '$url/'),
      _auth = 'Basic ${base64Encode(utf8.encode('$user:$key'))}';

  Future<(int, String)> _send(String method, String name, [String? body]) {
    Future<(int, String)> run() async {
      final rq = await _http.openUrl(method, base.resolve(name));
      rq.followRedirects = false; // never hand the key to another address
      rq.headers.set(HttpHeaders.authorizationHeader, _auth);
      if (method == 'PROPFIND') rq.headers.set('Depth', '1');
      if (body != null) {
        final bytes = utf8.encode(body);
        rq.headers.contentType = ContentType.json;
        rq.contentLength = bytes.length;
        rq.add(bytes);
      }
      final rs = await rq.close();
      return (rs.statusCode, await rs.transform(utf8.decoder).join());
    }

    return run().timeout(const Duration(seconds: 25));
  }

  Never _fail(String method, int status) =>
      throw HttpException('$method: $status');

  @override
  Future<List<String>> list() async {
    final (status, body) = await _send('PROPFIND', '');
    if (status != 207) _fail('PROPFIND', status);
    return [
      for (final e in XmlDocument.parse(
        body,
      ).findAllElements('href', namespaceUri: 'DAV:'))
        Uri.decodeComponent(e.innerText).split('/').last,
    ];
  }

  @override
  Future<String?> read(String name) async {
    final (status, body) = await _send('GET', name);
    if (status == 404) return null;
    if (status != 200) _fail('GET', status);
    return body;
  }

  @override
  Future<void> write(String name, String body) async {
    final (status, _) = await _send('PUT', name, body);
    if (status < 200 || status > 299) _fail('PUT', status);
  }
}

typedef Json = Map<String, dynamic>;

/// What was read from the server, or null if it is missing or unreadable (the
/// phone's own copy then replaces it).
Json? _parse(String? raw) {
  if (raw == null) return null;
  try {
    final j = jsonDecode(raw);
    return j is Map && j['app'] == 'StrideFree' ? Json.from(j) : null;
  } on FormatException {
    return null;
  }
}

/// Personal data: the most recent change wins. Workouts never change: both
/// sides are added together, minus those deleted on either one.
@visibleForTesting
Json mergeProfile(Json local, Json? remote) {
  int t(Json j) => ((j['me'] as Map)['t'] as num).toInt();
  final deleted = <String>{
    ...(local['deleted'] as List).cast<String>(),
    ...?(remote?['deleted'] as List?)?.cast<String>(),
  }.toList()..sort();
  final byId = <String, Json>{
    for (final side in [?remote, local])
      for (final s in side['sessions'] as List)
        (s as Map)['id'] as String: Json.from(s),
  };
  deleted.forEach(byId.remove);
  final sessions = byId.values.toList()
    ..sort((a, b) {
      final c = (b['start'] as String).compareTo(a['start'] as String);
      return c != 0 ? c : (a['id'] as String).compareTo(b['id'] as String);
    });
  return {
    'app': 'StrideFree',
    'v': 1,
    'me': remote != null && t(remote) > t(local) ? remote['me'] : local['me'],
    'deleted': deleted,
    'sessions': sessions,
  };
}

/// Per program the most recent change wins, a deletion (`p` null) included.
@visibleForTesting
Json mergePrograms(Json local, Json? remote) {
  final a = Json.from(local['items'] as Map);
  final b = Json.from((remote?['items'] as Map?) ?? const {});
  int t(dynamic e) => e == null ? -1 : ((e as Map)['t'] as num).toInt();
  final ids = {...a.keys, ...b.keys}.toList()..sort();
  return {
    'app': 'StrideFree',
    'v': 1,
    'items': {for (final id in ids) id: t(b[id]) > t(a[id]) ? b[id] : a[id]},
  };
}

class RemoteProfile {
  final String syncId, name;
  const RemoteProfile(this.syncId, this.name);
}

class SyncStore extends ChangeNotifier {
  final SyncRemote remote;
  final ProfileStore profiles;
  final SettingsStore settings;
  final HistoryStore history;
  final ProgramStore programs;

  /// No sync during a workout.
  final bool Function() busy;

  static const _url = String.fromEnvironment('SYNC_URL');

  /// null when the app was built without a server.
  static SyncStore? fromBuild(
    ProfileStore profiles,
    SettingsStore settings,
    HistoryStore history,
    ProgramStore programs,
    bool Function() busy,
  ) {
    if (_url.isEmpty || kIsWeb) return null;
    return SyncStore(
      WebDavRemote(
        _url,
        const String.fromEnvironment('SYNC_USER'),
        const String.fromEnvironment('SYNC_KEY'),
      ),
      profiles,
      settings,
      history,
      programs,
      busy,
    );
  }

  SyncStore(
    this.remote,
    this.profiles,
    this.settings,
    this.history,
    this.programs,
    this.busy,
  ) {
    for (final s in _watched) {
      s.addListener(_changed);
    }
    _life = AppLifecycleListener(onResume: sync);
  }

  late final AppLifecycleListener _life;
  List<Listenable> get _watched => [profiles, settings, history, programs];

  Timer? _debounce;
  bool _applying = false, _again = false;

  bool running = false;
  bool failed = false;
  DateTime? lastOk;

  /// Profiles on the server that this phone doesn't have.
  List<RemoteProfile> elsewhere = const [];

  @override
  void dispose() {
    for (final s in _watched) {
      s.removeListener(_changed);
    }
    _debounce?.cancel();
    _life.dispose();
    super.dispose();
  }

  void _changed() {
    if (_applying) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), sync);
  }

  Future<void> sync() async {
    // The end of the workout changes the history: synced then.
    if (busy()) return;
    if (running) {
      _again = true;
      return;
    }
    running = true;
    notifyListeners();
    try {
      for (final p in profiles.all.toList()) {
        if (!profiles.isBlank(p)) await _syncProfile(p);
      }
      await _syncPrograms();
      await _findOthers();
      failed = false;
      lastOk = DateTime.now();
    } catch (e) {
      failed = true;
      DiagnosticsLog.instance.event(
        'SYNC',
        'Failed: ${e is HttpException ? e.message : e.runtimeType}',
      );
    }
    running = false;
    notifyListeners();
    if (_again) {
      _again = false;
      _changed();
    }
  }

  /// Brings a profile from the server to this phone.
  Future<void> adopt(RemoteProfile r) async {
    profiles.adopt(r.name, r.syncId);
    elsewhere = [...elsewhere.where((e) => e.syncId != r.syncId)];
    notifyListeners();
    await sync();
  }

  static String _file(String syncId) => 'profile-$syncId.json';

  Future<void> _syncProfile(Profile p) async {
    String key(String k) => profileKey(p.id, k);
    var syncId = prefs.getString(key('syncId'));
    if (syncId == null) {
      syncId =
          '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
          '${Random.secure().nextInt(1 << 32).toRadixString(36)}';
      await prefs.setString(key('syncId'), syncId);
    }
    final raw = await remote.read(_file(syncId));
    // Deleted here, or a workout started, while waiting for the answer.
    if (busy() || !profiles.all.contains(p)) return;
    final there = _parse(raw);

    final local = _localProfile(p, isNew: there == null);
    final merged = mergeProfile(local, there);
    if (jsonEncode(merged) != jsonEncode(local)) _apply(p, merged);
    final body = jsonEncode(merged);
    if (body != raw) await remote.write(_file(syncId), body);
  }

  Json _localProfile(Profile p, {required bool isNew}) {
    String key(String k) => profileKey(p.id, k);
    return {
      'app': 'StrideFree',
      'v': 1,
      'me': {
        // 0: never touched on this phone, anything from the server is newer.
        't': prefs.getInt(key('updated')) ?? (isNew ? 1 : 0),
        'name': p.name,
        'weight': prefs.getDouble(key('weight')) ?? 75.0,
        'height': prefs.getDouble(key('height')) ?? 170.0,
        'age': prefs.getInt(key('age')) ?? 30,
        'speedLimit': prefs.getDouble(key('speedLimit')) ?? 16.0,
        'speedStep': prefs.getDouble(key('speedStep')) ?? 0.5,
        'weeklyGoal': prefs.getDouble(key('weeklyGoal')) ?? 20.0,
        'weeklySteps': prefs.getInt(key('weeklySteps')) ?? 25000,
        'goalKind': prefs.getString(key('goalKind')) ?? 'km',
        'favorites': prefs.getStringList(key('favorites')) ?? const <String>[],
        'coach': {
          'goal': prefs.getString(key('coachGoal')) ?? '',
          'days': prefs.getInt(key('coachDays')) ?? 3,
          'level': prefs.getInt(key('coachLevel')) ?? 0,
          'pace': prefs.getDouble(key('coachPace')) ?? 0.0,
          'since': prefs.getInt(key('coachSince')) ?? 0,
        },
      },
      'deleted': [...?prefs.getStringList(key('deleted'))]..sort(),
      'sessions': jsonDecode(prefs.getString(key('history')) ?? '[]') as List,
    };
  }

  void _apply(Profile p, Json merged) {
    String key(String k) => profileKey(p.id, k);
    final me = merged['me'] as Map;
    _applying = true;
    try {
      prefs.setInt(key('updated'), (me['t'] as num).toInt());
      for (final k in const [
        'weight',
        'height',
        'speedLimit',
        'speedStep',
        'weeklyGoal',
      ]) {
        prefs.setDouble(key(k), (me[k] as num).toDouble());
      }
      prefs.setInt(key('age'), (me['age'] as num).toInt());
      // Missing when the other phone still has an older version.
      if (me['weeklySteps'] case final num n) {
        prefs.setInt(key('weeklySteps'), n.toInt());
      }
      if (me['goalKind'] case final String g) {
        prefs.setString(key('goalKind'), g);
      }
      if (me['favorites'] case final List<dynamic> f) {
        prefs.setStringList(key('favorites'), f.cast<String>());
      }
      if (me['coach'] case final Map<dynamic, dynamic> c) {
        storeCoach(prefs, key, c);
      }
      prefs.setStringList(
        key('deleted'),
        (merged['deleted'] as List).cast<String>(),
      );
      prefs.setString(key('history'), jsonEncode(merged['sessions']));
      profiles.setSyncedName(p, me['name'] as String);
      if (p == profiles.current) {
        settings.reload();
        history.reload();
      }
    } finally {
      _applying = false;
    }
  }

  Future<void> _syncPrograms() async {
    const file = 'programs.json';
    final raw = await remote.read(file);
    if (busy()) return;
    final times = programs.times;
    final local = {
      'app': 'StrideFree',
      'v': 1,
      'items': {
        for (final MapEntry(key: id, value: t) in times.entries)
          id: {'t': t, 'p': null},
        for (final p in programs.custom)
          p.id: {'t': times[p.id] ?? 1, 'p': p.toJson()},
      },
    };
    final merged = mergePrograms(local, _parse(raw));
    final items = merged['items'] as Map, mine = local['items'] as Map;
    if (items.isEmpty) return;
    final changed = <String, WorkoutProgram?>{
      for (final MapEntry(key: id, value: e) in items.entries)
        if (!identical(e, mine[id]))
          id as String: e['p'] == null
              ? null
              : WorkoutProgram.fromJson(Json.from(e['p'] as Map)),
    };
    _applying = true;
    try {
      programs.applySynced(changed, {
        for (final MapEntry(key: id, value: e) in items.entries)
          id as String: (e['t'] as num).toInt(),
      });
    } finally {
      _applying = false;
    }
    final body = jsonEncode(merged);
    if (body != raw) await remote.write(file, body);
  }

  Future<void> _findOthers() async {
    final mine = {
      for (final p in profiles.all) prefs.getString(profileKey(p.id, 'syncId')),
    };
    final known = {for (final r in elsewhere) r.syncId: r};
    final found = <RemoteProfile>[];
    for (final f in await remote.list()) {
      final id = RegExp(r'^profile-(\w+)\.json$').firstMatch(f)?.group(1);
      if (id == null || mine.contains(id)) continue;
      final r = known[id];
      if (r != null) {
        found.add(r);
        continue;
      }
      final j = _parse(await remote.read(f));
      if (j == null) continue;
      found.add(RemoteProfile(id, (j['me'] as Map)['name'] as String));
    }
    elsewhere = found;
  }
}
