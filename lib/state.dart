// App state: settings, programs, history, devices and the active workout.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, Locale;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'background.dart';
import 'coach_voice.dart';
import 'cue.dart';
import 'diagnostics.dart';
import 'devices.dart';
import 'l10n.dart';
import 'models.dart';

late SharedPreferences prefs;

/// Prefix for what belongs to one person (body data, goals, history). The first
/// profile has none, so data saved before profiles existed stays where it was.
String profileKey(String id, String key) => id.isEmpty ? key : '$id/$key';

String _mine(String key) => profileKey(prefs.getString('profile') ?? '', key);

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

// ---------------------------------------------------------------------------
/// Writes a coach plan received from a backup or from the sync server.
void storeCoach(
  SharedPreferences prefs,
  String Function(String) key,
  Map<dynamic, dynamic> c,
) {
  prefs.setString(key('coachGoal'), c['goal'] as String? ?? '');
  prefs.setInt(key('coachDays'), (c['days'] as num?)?.toInt() ?? 3);
  prefs.setInt(key('coachLevel'), (c['level'] as num?)?.toInt() ?? 0);
  prefs.setDouble(key('coachPace'), (c['pace'] as num?)?.toDouble() ?? 0);
  prefs.setInt(key('coachSince'), (c['since'] as num?)?.toInt() ?? 0);
}

class SettingsStore extends ChangeNotifier {
  late double weightKg, heightCm;

  SettingsStore() {
    _loadMine();
  }

  void _loadMine() {
    weightKg = prefs.getDouble(_mine('weight')) ?? 75;
    heightCm = prefs.getDouble(_mine('height')) ?? 170;
    age = prefs.getInt(_mine('age')) ?? 30;
    speedLimit = prefs.getDouble(_mine('speedLimit')) ?? 16;
    speedStep = prefs.getDouble(_mine('speedStep')) ?? 0.5;
    weeklyGoalKm = prefs.getDouble(_mine('weeklyGoal')) ?? 20;
    weeklyGoalSteps = prefs.getInt(_mine('weeklySteps')) ?? 25000;
    goalKind = prefs.getString(_mine('goalKind')) ?? 'km';
    favorites = prefs.getStringList(_mine('favorites')) ?? const [];
    coachGoal = prefs.getString(_mine('coachGoal')) ?? '';
    coachDays = (prefs.getInt(_mine('coachDays')) ?? 3).clamp(2, 5);
    coachLevel = (prefs.getInt(_mine('coachLevel')) ?? 0).clamp(0, 2);
    coachPace = prefs.getDouble(_mine('coachPace')) ?? 0;
    coachSince = prefs.getInt(_mine('coachSince')) ?? 0;
  }

  /// Another profile was selected.
  void reload() {
    _loadMine();
    notifyListeners();
  }

  /// The app's 3 s countdown on start. null = not asked yet (counts down).
  /// Can be turned off if the treadmill already does its own countdown.
  bool? appCountdown = prefs.getBool('countdown');

  /// Beeps before each speed change of a program.
  bool beeps = prefs.getBool('beeps') ?? true;

  void setBeeps(bool v) {
    prefs.setBool('beeps', beeps = v);
    notifyListeners();
  }

  /// The coach speaks French only: on by default for those who read it.
  bool get coachVoice => _coachVoice ?? l10n.localeName.startsWith('fr');
  bool? _coachVoice = prefs.getBool('coachVoice');

  void setCoachVoice(bool v) {
    prefs.setBool('coachVoice', _coachVoice = v);
    notifyListeners();
  }

  /// 'light', 'dark' or 'system'.
  String theme = prefs.getString('theme') ?? 'light';

  void setTheme(String v) {
    prefs.setString('theme', theme = v);
    notifyListeners();
  }

  void setAppCountdown(bool v) {
    prefs.setBool('countdown', appCountdown = v);
    notifyListeners();
  }

  late int age;
  late double speedLimit, speedStep, weeklyGoalKm;
  late int weeklyGoalSteps;

  /// What the weekly goal counts: 'km', 'steps' or 'both'.
  late String goalKind;

  bool get goalInKm => goalKind != 'steps';
  bool get goalInSteps => goalKind != 'km';

  /// Whether a week of [km] and [steps] meets the goal: with 'both', each one.
  bool weekDone(double km, int steps) =>
      (!goalInKm || km >= weeklyGoalKm) &&
      (!goalInSteps || steps >= weeklyGoalSteps);

  /// Ids of this person's favourite programs.
  late List<String> favorites;

  void toggleFavorite(String id) {
    favorites = [
      for (final f in favorites)
        if (f != id) f,
      if (!favorites.contains(id)) id,
    ];
    prefs.setStringList(_mine('favorites'), favorites);
    prefs.setInt(_mine('updated'), _nowMs());
    notifyListeners();
  }

  /// The coach's plan (see coach.dart): goal name ('' = no plan), sessions a
  /// week, level 0 to 2, km/h added to the efforts, start of the plan (ms).
  late String coachGoal;
  late int coachDays, coachLevel, coachSince;
  late double coachPace;

  /// Choosing another goal, or [restart], starts the plan over.
  void setCoach({
    String? goal,
    int? days,
    int? level,
    double? pace,
    bool restart = false,
  }) {
    if (restart || (goal != null && goal != coachGoal)) {
      prefs.setInt(_mine('coachSince'), coachSince = _nowMs());
      prefs.setDouble(_mine('coachPace'), coachPace = 0);
    }
    if (goal != null) prefs.setString(_mine('coachGoal'), coachGoal = goal);
    if (days != null) prefs.setInt(_mine('coachDays'), coachDays = days);
    if (level != null) prefs.setInt(_mine('coachLevel'), coachLevel = level);
    if (pace != null) {
      coachPace = pace.clamp(-1.0, 2.0);
      prefs.setDouble(_mine('coachPace'), coachPace);
    }
    prefs.setInt(_mine('updated'), _nowMs());
    notifyListeners();
  }

  bool fitshowMiles = prefs.getBool('fsMiles') ?? false;
  bool preferFitShow = prefs.getBool('fsPrefer') ?? false;

  /// Diagnostic logging of Bluetooth connections. Off unless the user enables
  /// it in Profile > Diagnostics. The log file itself is optional.
  bool diagnosticsLogEnabled = prefs.getBool('diagLog') ?? kIsWeb;

  void setDiagnosticsLog(bool v) {
    prefs.setBool('diagLog', diagnosticsLogEnabled = v);
    notifyListeners();
  }

  /// UI language: 'system', 'tr', 'en', 'es' or 'fr'.
  String language = prefs.getString('lang') ?? 'system';

  /// Language for MaterialApp; null follows the phone's language.
  Locale? get localeOverride => language == 'system' ? null : Locale(language);

  /// Applies the saved language choice to the l10n layer.
  void applyLanguage() {
    applyLocale(switch (language) {
      'tr' => const Locale('tr'),
      'en' => const Locale('en'),
      'es' => const Locale('es'),
      'fr' => const Locale('fr'),
      _ => resolvedSystemLocale(),
    });
  }

  void setLanguage(String v) {
    prefs.setString('lang', language = v);
    applyLanguage();
    notifyListeners();
  }

  /// For treadmills without motorized incline, inclined by raising the front feet.
  bool manualInclineEnabled = prefs.getBool('manIncEnabled') ?? false;

  /// Whether the incline feet are currently attached (toggled from the workout screen).
  bool manualInclineActive = prefs.getBool('manIncActive') ?? true;

  /// Treadmill incline (%) with the feet attached.
  double manualInclinePct = prefs.getDouble('manIncPct') ?? 5;

  /// The manual incline value if in use, otherwise null.
  double? get manualIncline =>
      manualInclineEnabled && manualInclineActive ? manualInclinePct : null;

  void setFitShow({bool? miles, bool? prefer}) {
    if (miles != null) prefs.setBool('fsMiles', fitshowMiles = miles);
    if (prefer != null) prefs.setBool('fsPrefer', preferFitShow = prefer);
    notifyListeners();
  }

  void setManualIncline({bool? enabled, bool? active, double? pct}) {
    if (enabled != null) {
      prefs.setBool('manIncEnabled', manualInclineEnabled = enabled);
    }
    if (active != null) {
      prefs.setBool('manIncActive', manualInclineActive = active);
    }
    if (pct != null) prefs.setDouble('manIncPct', manualInclinePct = pct);
    notifyListeners();
  }

  int get maxHr => 220 - age;

  Map<String, dynamic> toJson() => {
    'weight': weightKg,
    'height': heightCm,
    if (appCountdown != null) 'countdown': appCountdown,
    'age': age,
    'speedLimit': speedLimit,
    'speedStep': speedStep,
    'weeklyGoal': weeklyGoalKm,
    'weeklySteps': weeklyGoalSteps,
    'goalKind': goalKind,
    'favorites': favorites,
    'coach': {
      'goal': coachGoal,
      'days': coachDays,
      'level': coachLevel,
      'pace': coachPace,
      'since': coachSince,
    },
    'manIncEnabled': manualInclineEnabled,
    'manIncPct': manualInclinePct,
  };

  void restore(Map<String, dynamic> j) {
    double? d(String k) => (j[k] as num?)?.toDouble();
    final cd = j['countdown'];
    if (cd is bool) setAppCountdown(cd);
    if (j['favorites'] case final List<dynamic> f) {
      favorites = f.cast<String>().toList();
      prefs.setStringList(_mine('favorites'), favorites);
    }
    if (j['coach'] case final Map<dynamic, dynamic> c) {
      storeCoach(prefs, _mine, c);
      _loadMine();
    }
    setManualIncline(enabled: j['manIncEnabled'] as bool?, pct: d('manIncPct'));
    update(
      weight: d('weight'),
      height: d('height'),
      age: (j['age'] as num?)?.toInt(),
      limit: d('speedLimit'),
      step: d('speedStep'),
      weekly: d('weeklyGoal'),
      weeklySteps: (j['weeklySteps'] as num?)?.toInt(),
      goal: j['goalKind'] as String?,
    );
  }

  void update({
    double? weight,
    double? height,
    int? age,
    double? limit,
    double? step,
    double? weekly,
    int? weeklySteps,
    String? goal,
  }) {
    prefs.setInt(_mine('updated'), _nowMs());
    if (weight != null) prefs.setDouble(_mine('weight'), weightKg = weight);
    if (height != null) prefs.setDouble(_mine('height'), heightCm = height);
    if (age != null) prefs.setInt(_mine('age'), this.age = age);
    if (limit != null) prefs.setDouble(_mine('speedLimit'), speedLimit = limit);
    if (step != null) prefs.setDouble(_mine('speedStep'), speedStep = step);
    if (weekly != null) {
      prefs.setDouble(_mine('weeklyGoal'), weeklyGoalKm = weekly);
    }
    if (weeklySteps != null) {
      prefs.setInt(_mine('weeklySteps'), weeklyGoalSteps = weeklySteps);
    }
    if (goal != null) prefs.setString(_mine('goalKind'), goalKind = goal);
    notifyListeners();
  }

  /// Heart rate zone 1..5 (0 = no data)
  int hrZone(int? hr) {
    if (hr == null || hr <= 0) return 0;
    final p = hr / maxHr;
    if (p < 0.6) return 1;
    if (p < 0.7) return 2;
    if (p < 0.8) return 3;
    if (p < 0.9) return 4;
    return 5;
  }
}

// ---------------------------------------------------------------------------
class Profile {
  final String id;
  String name;
  Profile(this.id, this.name);
}

/// Several people on one phone: each has their own body data, goals and history.
class ProfileStore extends ChangeNotifier {
  final SettingsStore settings;
  final HistoryStore history;
  final List<Profile> all = [];

  ProfileStore(this.settings, this.history) {
    final raw = prefs.getString('profiles');
    if (raw != null) {
      for (final e in jsonDecode(raw) as List) {
        all.add(Profile(e['id'] as String, e['name'] as String));
      }
    }
    if (all.isEmpty) all.add(Profile('', ''));
  }

  Profile get current {
    final id = prefs.getString('profile') ?? '';
    return all.firstWhere((p) => p.id == id, orElse: () => all.first);
  }

  static String nameOf(Profile p) =>
      p.name.isEmpty ? l10n.defaultProfileName : p.name;

  /// Nothing personal in it yet: can be replaced by a profile from the server.
  bool isBlank(Profile p) =>
      p.name.isEmpty &&
      ![
        'updated',
        'history',
        'activeWorkout',
        'syncId',
        'weight',
        'height',
      ].any((k) => prefs.containsKey(profileKey(p.id, k)));

  /// Takes over a profile that lives on the sync server; its data follows.
  Profile adopt(String name, String syncId) {
    var p = all.first;
    if (isBlank(p)) {
      p.name = name;
    } else {
      p = Profile('p${DateTime.now().microsecondsSinceEpoch}', name);
      all.add(p);
    }
    prefs.setString(profileKey(p.id, 'syncId'), syncId);
    _save();
    select(p);
    return p;
  }

  /// Name changed on another phone.
  void setSyncedName(Profile p, String name) {
    if (p.name == name) return;
    p.name = name;
    _save();
  }

  void _save() {
    prefs.setString(
      'profiles',
      jsonEncode([
        for (final p in all) {'id': p.id, 'name': p.name},
      ]),
    );
    notifyListeners();
  }

  void select(Profile p) {
    prefs.setString('profile', p.id);
    settings.reload();
    history.reload();
    notifyListeners();
  }

  void add(String name) {
    final p = Profile('p${DateTime.now().microsecondsSinceEpoch}', name);
    all.add(p);
    _save();
    select(p);
  }

  void rename(Profile p, String name) {
    p.name = name;
    prefs.setInt(profileKey(p.id, 'updated'), _nowMs());
    _save();
  }

  /// Deletes an added profile and everything recorded for it.
  Future<void> remove(Profile p) async {
    if (p.id.isEmpty) return;
    select(all.first);
    all.remove(p);
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('${p.id}/')) await prefs.remove(k);
    }
    _save();
  }
}

// ---------------------------------------------------------------------------
class ProgramStore extends ChangeNotifier {
  final List<WorkoutProgram> custom = [];

  ProgramStore() {
    final raw = prefs.getString('programs');
    if (raw != null) {
      custom.addAll(
        (jsonDecode(raw) as List).map(
          (e) => WorkoutProgram.fromJson(Map<String, dynamic>.from(e as Map)),
        ),
      );
    }
  }

  List<WorkoutProgram> get all => [...builtInPrograms, ...custom];

  void _save() {
    prefs.setString(
      'programs',
      jsonEncode(custom.map((p) => p.toJson()).toList()),
    );
    notifyListeners();
  }

  /// When each program was last changed or deleted (for the sync).
  Map<String, int> get times => Map<String, int>.from(
    jsonDecode(prefs.getString('programTimes') ?? '{}'),
  );

  void _touch(Iterable<String> ids) {
    final now = _nowMs();
    prefs.setString(
      'programTimes',
      jsonEncode({...times, for (final id in ids) id: now}),
    );
  }

  /// Result of a merge with the server: [changed] holds null for a deletion.
  void applySynced(
    Map<String, WorkoutProgram?> changed,
    Map<String, int> newTimes,
  ) {
    for (final MapEntry(key: id, value: p) in changed.entries) {
      final i = custom.indexWhere((e) => e.id == id);
      if (p == null) {
        if (i >= 0) custom.removeAt(i);
      } else {
        i >= 0 ? custom[i] = p : custom.add(p);
      }
    }
    prefs.setString('programTimes', jsonEncode(newTimes));
    if (changed.isNotEmpty) _save();
  }

  void upsert(WorkoutProgram p) {
    _touch([p.id]);
    final i = custom.indexWhere((e) => e.id == p.id);
    i >= 0 ? custom[i] = p : custom.add(p);
    _save();
  }

  void remove(String id) {
    custom.removeWhere((p) => p.id == id);
    _touch([id]);
    _save();
  }

  int importMany(Iterable<WorkoutProgram> incoming) {
    var added = 0;
    for (final p in incoming) {
      if (custom.any((e) => e.id == p.id)) continue;
      custom.add(p);
      _touch([p.id]);
      added++;
    }
    _save();
    return added;
  }
}

// ---------------------------------------------------------------------------
class HistoryStore extends ChangeNotifier {
  final List<WorkoutSession> sessions = [];

  HistoryStore() {
    _load();
  }

  /// Another profile was selected.
  void reload() {
    sessions.clear();
    _load();
    notifyListeners();
  }

  void _load() {
    final raw = prefs.getString(_mine('history'));
    if (raw != null) {
      sessions.addAll(
        (jsonDecode(raw) as List).map(
          (e) => WorkoutSession.fromJson(Map<String, dynamic>.from(e as Map)),
        ),
      );
      sessions.sort((a, b) => b.start.compareTo(a.start));
    }
  }

  void _save() {
    prefs.setString(
      _mine('history'),
      jsonEncode(sessions.map((s) => s.toJson()).toList()),
    );
    notifyListeners();
  }

  void add(WorkoutSession s) {
    sessions.insert(0, s);
    _save();
  }

  void remove(String id) {
    sessions.removeWhere((s) => s.id == id);
    // Remembered, or the next sync would bring it back.
    final key = _mine('deleted');
    prefs.setStringList(key, [...?prefs.getStringList(key), id]);
    _save();
  }

  /// Skips a workout that already exists (start within ±2 min and similar duration).
  /// Returns the number added.
  int importMany(Iterable<WorkoutSession> incoming) {
    var added = 0;
    for (final s in incoming) {
      final dup = sessions.any(
        (e) =>
            e.start.difference(s.start).inSeconds.abs() < 120 &&
            (e.durationSec - s.durationSec).abs() < 120,
      );
      if (dup) continue;
      sessions.add(s);
      added++;
    }
    sessions.sort((a, b) => b.start.compareTo(a.start));
    _save();
    return added;
  }

  /// Daily km totals for this week (starting Monday)
  List<double> thisWeekKm() => _thisWeek((s) => s.distanceKm);

  /// Daily step totals for this week (starting Monday)
  List<double> thisWeekSteps() => _thisWeek((s) => (s.steps ?? 0).toDouble());

  List<double> _thisWeek(double Function(WorkoutSession) of) {
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));
    final out = List<double>.filled(7, 0);
    for (final s in sessions) {
      final d = s.start.difference(monday).inDays;
      if (!s.start.isBefore(monday) && d < 7) out[d] += of(s);
    }
    return out;
  }

  double get totalKm => sessions.fold(0.0, (a, s) => a + s.distanceKm);
  double get totalKcal => sessions.fold(0.0, (a, s) => a + s.kcal);
  int get totalSec => sessions.fold(0, (a, s) => a + s.durationSec);

  /// Streak of consecutive workout days
  int get streakDays {
    if (sessions.isEmpty) return 0;
    final days = sessions
        .map((s) => DateTime(s.start.year, s.start.month, s.start.day))
        .toSet();
    var day = DateTime.now();
    day = DateTime(day.year, day.month, day.day);
    if (!days.contains(day)) day = day.subtract(const Duration(days: 1));
    var n = 0;
    while (days.contains(day)) {
      n++;
      day = day.subtract(const Duration(days: 1));
    }
    return n;
  }

  WorkoutSession? get longestRun => sessions.isEmpty
      ? null
      : sessions.reduce((a, b) => a.distanceKm >= b.distanceKm ? a : b);
}

// ---------------------------------------------------------------------------
class DeviceManager extends ChangeNotifier {
  Treadmill? treadmill;
  HeartRateMonitor? hrm;
  TreadmillData last = const TreadmillData();
  int? strapHr;
  String? error;
  bool busy = false;

  /// True during a workout: tries to reconnect automatically if the connection drops.
  bool keepAlive = false;
  bool reconnecting = false;
  Future<Treadmill> Function()? _lastMake;

  final _dataCtrl = StreamController<TreadmillData>.broadcast();
  Stream<TreadmillData> get data => _dataCtrl.stream;

  StreamSubscription? _dataSub, _connSub, _hrSub;

  bool get connected => treadmill != null;
  int? get heartRate => strapHr ?? last.heartRate;

  Future<void> connectDemo() => _attach(() async {
    DiagnosticsLog.instance.event('BLE', 'Demo mode: simulated treadmill');
    return SimulatedTreadmill();
  });

  Future<void> connectTreadmill(BluetoothDevice d, SettingsStore s) {
    DiagnosticsLog.instance.event(
      'BLE',
      'Connect treadmill name="${d.platformName}" adv="${d.advName}" '
          'id=${d.remoteId}; preferFitShow=${s.preferFitShow} '
          'fitshowMiles=${s.fitshowMiles} appCountdown=${s.appCountdown}',
    );
    return _attach(
      () => connectAnyTreadmill(
        d,
        age: s.age,
        weightKg: s.weightKg,
        fitshowMiles: s.fitshowMiles,
        preferFitShow: s.preferFitShow,
      ),
    );
  }

  Future<bool> _attach(Future<Treadmill> Function() make) async {
    busy = true;
    error = null;
    notifyListeners();
    var ok = false;
    try {
      await disconnectTreadmill();
      final t = await make();
      treadmill = t;
      _lastMake = t.isDemo ? null : make;
      DiagnosticsLog.instance.event('BLE', 'Treadmill connected: ${t.name}');
      _dataSub = t.data.listen((d) {
        last = d;
        _dataCtrl.add(d);
        notifyListeners();
      });
      _connSub = t.connection.listen((connected) {
        DiagnosticsLog.instance.event(
          'BLE',
          'Treadmill connection changed: connected=$connected',
        );
        if (!connected && treadmill == t) {
          _clearTreadmill();
          if (keepAlive && _lastMake != null) {
            _reconnectLoop();
          } else {
            error = l10n.treadmillConnectionLost;
            notifyListeners();
          }
        }
      });
      ok = true;
    } catch (e) {
      DiagnosticsLog.instance.event('BLE', 'Treadmill connection failed: $e');
      error = e.toString().replaceFirst('Exception: ', '');
    }
    busy = false;
    notifyListeners();
    return ok;
  }

  /// If the connection drops during a workout, retries every 5 s for 2 minutes.
  Future<void> _reconnectLoop() async {
    if (reconnecting) return;
    reconnecting = true;
    error = l10n.connectionLostReconnecting;
    DiagnosticsLog.instance.event(
      'BLE',
      'Reconnect loop started (treadmill disconnected during workout)',
    );
    notifyListeners();
    final make = _lastMake!;
    for (var i = 0; i < 24 && keepAlive && treadmill == null; i++) {
      await Future.delayed(const Duration(seconds: 5));
      if (!keepAlive || treadmill != null) break;
      if (await _attach(make)) break;
    }
    reconnecting = false;
    DiagnosticsLog.instance.event(
      'BLE',
      'Reconnect loop finished: ${treadmill == null ? 'failed' : 'connected'}',
    );
    error = treadmill == null ? l10n.couldNotReconnectTreadmill : null;
    notifyListeners();
  }

  void _clearTreadmill() {
    _dataSub?.cancel();
    _connSub?.cancel();
    treadmill = null;
    last = const TreadmillData();
    notifyListeners();
  }

  Future<void> disconnectTreadmill() async {
    final t = treadmill;
    DiagnosticsLog.instance.event(
      'BLE',
      'Disconnect treadmill requested: ${t?.name ?? '(none)'}',
    );
    _clearTreadmill();
    await t?.disconnect();
  }

  Future<void> connectHrm(BluetoothDevice d) async {
    busy = true;
    error = null;
    DiagnosticsLog.instance.event(
      'BLE',
      'Connect heart-rate monitor name="${d.platformName}" '
          'adv="${d.advName}" id=${d.remoteId}',
    );
    notifyListeners();
    try {
      await disconnectHrm();
      final m = await HeartRateMonitor.connect(d);
      hrm = m;
      DiagnosticsLog.instance.event(
        'BLE',
        'Heart-rate monitor connected: ${m.name}',
      );
      _hrSub = m.heartRate.listen((v) {
        strapHr = v > 0 ? v : null;
        notifyListeners();
      });
    } catch (e) {
      DiagnosticsLog.instance.event(
        'BLE',
        'Heart-rate monitor connection failed: $e',
      );
      error = e.toString().replaceFirst('Exception: ', '');
    }
    busy = false;
    notifyListeners();
  }

  Future<void> disconnectHrm() async {
    if (hrm != null) {
      DiagnosticsLog.instance.event(
        'BLE',
        'Disconnect heart-rate monitor: ${hrm!.name}',
      );
    }
    await _hrSub?.cancel();
    await hrm?.disconnect();
    hrm = null;
    strapHr = null;
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
enum RunState { idle, countdown, starting, running, paused }

const _kActiveWorkout = 'activeWorkout';

class WorkoutController extends ChangeNotifier {
  final DeviceManager dev;
  final SettingsStore settings;
  final HistoryStore history;
  late final AppLifecycleListener _lifecycle;

  WorkoutController(this.dev, this.settings, this.history) {
    // Save immediately when the app goes to the background.
    _lifecycle = AppLifecycleListener(
      onHide: _autosave,
      onPause: _autosave,
      onDetach: _autosave,
    );
  }

  /// Speaks during the workout.
  late final CoachVoice voice = CoachVoice(this);

  RunState state = RunState.idle;
  int countdown = 0;
  WorkoutProgram? program;
  Goal goal = Goal.none;

  int elapsed = 0;
  double distanceM = 0;
  double kcal = 0;
  double elevationM = 0;
  double steps = 0;
  double maxSpeed = 0;
  double targetSpeed = 0;
  double targetIncline = 0;
  int segmentIndex = -1;
  final List<double> speedSamples = [];
  final List<int> hrSamples = [];
  double _hrSum = 0, _hrWeight = 0;
  int _maxHr = 0;

  /// Auto-paused because the connection dropped
  bool pausedByDisconnect = false;

  /// The treadmill is still stopped after Start/Resume (commands didn't take or it
  /// is waiting to be started with its own button): show a guiding warning.
  bool beltNotMoving = false;

  // If the treadmill stops shortly after start, resend the speed command:
  // many FTMS treadmills ignore speed commands sent during the post-Start countdown.
  DateTime? _kickUntil;
  DateTime? _lastKick;

  /// How long to wait for the treadmill's own start signal before showing the
  /// controls anyway (longer than the usual 3-5 s console countdown).
  @visibleForTesting
  Duration startTimeout = const Duration(seconds: 8);
  int _startId = 0; // a cancelled start must not resume into the next one

  // ---- safety: the treadmill's own console always wins ----

  /// Clock, replaceable in tests.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;
  DateTime get time => clock();

  /// Paused because the belt was stopped from the treadmill itself.
  bool pausedByBelt = false;

  /// Goal/program reached: slowing down step by step before stopping.
  bool coolingDown = false;
  DateTime? _coolUntil;

  /// Speed being worked back up to after a pause (null: not ramping).
  double? get rampGoal => _rampGoal;
  double? _rampGoal;

  /// A resumed belt restarts at this speed at most (km/h), then climbs.
  static const _gentleSpeed = 3.0;

  /// How much of the program's speeds to apply: lowered when the user slows down.
  double _effort = 1;

  DateTime? _lastCommand;
  double? _kickLow, _kickPeak; // belt speed seen while waiting for the target
  bool _beltMoved = false;
  DateTime? _watchFrom, _beltZeroSince, _beltBackSince;
  double? _offSpeed; // steady speed that differs from the target
  DateTime? _offSince;

  Timer? _timer;
  StreamSubscription? _dataSub;
  int? _lastDeviceDist;
  bool _usingDeviceDist = false;
  int? _lastDeviceElapsed;
  DateTime? _lastDataAt;

  // iOS suspends the app in the background (no Bluetooth background mode).
  // On return, the gap is made up from the treadmill's own counters.
  static const _gapThreshold = 15.0; // s
  double _pendingGap = 0; // suspended time waiting to be made up
  double _lastV = 0, _lastInc = 0; // speed/incline before suspension
  int? _lastDeviceSteps;
  bool _usingDeviceSteps = false;
  DateTime? _startTime;

  // A treadmill that counts real steps stops counting when nobody is on it.
  // Once seen working, its counters are trusted from the first second: an empty
  // belt then adds no distance, steps or calories.
  static const _kRealCounters = 'realCounters';
  DateTime? _lastStepAt;

  bool get _countersKnown => (prefs.getStringList(_kRealCounters) ?? const [])
      .contains(dev.treadmill?.name);

  void _rememberCounters() {
    final name = dev.treadmill?.name;
    if (name == null || _countersKnown) return;
    prefs.setStringList(_kRealCounters, [
      ...?prefs.getStringList(_kRealCounters),
      name,
    ]);
  }

  bool _someoneWalking(DateTime now) =>
      !_countersKnown ||
      (_lastStepAt != null && now.difference(_lastStepAt!).inSeconds < 5);

  // Duration is computed from the wall clock: no drift even if the app sleeps.
  double _accumSec = 0;
  DateTime? _runningSince;
  DateTime? _lastTick;
  int _nextSampleAt = 5;
  int _lastSavedAt = 0;

  double get speed => dev.last.speedKmh ?? 0;

  /// If manual incline is on, use it instead of the treadmill's reported value
  /// (such treadmills don't know the incline and usually report 0).
  double get incline =>
      settings.manualIncline ?? dev.last.inclinePct ?? targetIncline;
  int? get hr => dev.heartRate;
  bool get active => state != RunState.idle;

  double? get paceMinPerKm => speed < 0.5 ? null : 60 / speed;

  int _elapsedNow() {
    final run = _runningSince == null
        ? 0.0
        : clock().difference(_runningSince!).inMilliseconds / 1000;
    return (_accumSec + run).floor();
  }

  Segment? get currentSegment =>
      (program != null &&
          segmentIndex >= 0 &&
          segmentIndex < program!.segments.length)
      ? program!.segments[segmentIndex]
      : null;

  Segment? get nextSegment =>
      (program != null && segmentIndex + 1 < program!.segments.length)
      ? program!.segments[segmentIndex + 1]
      : null;

  int get segmentRemaining {
    if (program == null || segmentIndex < 0) return 0;
    var end = 0;
    for (var i = 0; i <= segmentIndex; i++) {
      end += program!.segments[i].durationSec;
    }
    return end > elapsed ? end - elapsed : 0;
  }

  /// 0..1 – progress toward the goal / program (null in a free run)
  double? get progress {
    if (program != null) return (elapsed / program!.totalSec).clamp(0, 1);
    return switch (goal.type) {
      GoalType.none => null,
      GoalType.time => (elapsed / (goal.value * 60)).clamp(0, 1),
      GoalType.distance => (distanceM / 1000 / goal.value).clamp(0, 1),
      GoalType.calories => (kcal / goal.value).clamp(0, 1),
    };
  }

  String get title =>
      program?.name ??
      (goal.type == GoalType.none
          ? l10n.freeRun
          : '${l10n.goal}: ${goal.label}');

  // ---------------- flow ----------------

  Future<void> begin({WorkoutProgram? program, Goal goal = Goal.none}) async {
    if (dev.treadmill == null || active) return;
    this.program = program;
    this.goal = goal;
    _reset();
    WakelockPlus.enable().catchError((_) {});
    if (settings.appCountdown == false) {
      // The treadmill does its own countdown: skip the app's countdown and let
      // the start flow show the starting screen while the belt starts.
      countdown = 0;
      // Open the screen immediately; the belt's real start is awaited inside.
      unawaited(_startRunning());
      return;
    }
    state = RunState.countdown;
    countdown = 3;
    notifyListeners();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (state != RunState.countdown) return;
      countdown--;
      HapticFeedback.mediumImpact();
      if (countdown <= 0) {
        _timer?.cancel();
        await _startRunning();
      }
      notifyListeners();
    });
  }

  void _reset() {
    elapsed = 0;
    distanceM = 0;
    kcal = 0;
    elevationM = 0;
    steps = 0;
    maxSpeed = 0;
    segmentIndex = -1;
    speedSamples.clear();
    hrSamples.clear();
    _hrSum = _hrWeight = 0;
    _maxHr = 0;
    _lastDeviceDist = null;
    _usingDeviceDist = false;
    _lastDeviceElapsed = null;
    _lastDataAt = null;
    _pendingGap = 0;
    _lastV = _lastInc = 0;
    _lastDeviceSteps = null;
    _usingDeviceSteps = false;
    _lastStepAt = null;
    _accumSec = 0;
    _runningSince = null;
    _lastTick = null;
    _nextSampleAt = 5;
    _lastSavedAt = 0;
    pausedByDisconnect = false;
    beltNotMoving = false;
    _kickUntil = null;
    _effort = 1;
    _lastCommand = null;
    _resetSafety();
  }

  void _resetSafety() {
    pausedByBelt = false;
    coolingDown = false;
    _coolUntil = null;
    _rampGoal = null;
    _beltMoved = false;
    _watchFrom = null;
    _beltZeroSince = null;
    _beltBackSince = null;
    _offSpeed = null;
    _offSince = null;
  }

  Future<void> _startRunning() async {
    final t = dev.treadmill;
    if (t == null) {
      finish();
      return;
    }
    dev.keepAlive = true;

    // A treadmill with a native countdown reports its own real start. Keep the
    // app clock stopped and hold the target speed/incline until then. Treadmills
    // without a reliable start signal keep the previous immediate-start behavior.
    if (!t.supportsStartDetection) {
      _startTime = clock();
      _runningSince = _startTime;
      _lastTick = _startTime;
      state = RunState.running;
      WorkoutBackground.start(title, l10n.workoutStarted);
      voice.start();
      await t.start();
      await _applyInitialTarget(t);
      _armKick(coasting: true);
      _dataSub = dev.data.listen(_onData);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
      notifyListeners();
      return;
    }

    final startId = ++_startId;
    bool cancelled() => state != RunState.starting || startId != _startId;
    state = RunState.starting;
    countdown = 0;
    notifyListeners();
    WorkoutBackground.start(title, l10n.starting);
    try {
      await t.start();
      if (cancelled()) return;
      // Some treadmills (e.g. Mobvoi) expose time/distance counters that stay at
      // 0, so the start signal never comes. Don't lock the user out of the
      // controls: carry on after [startTimeout], _kickIfStalled does the rest.
      await t.waitForStart().timeout(
        startTimeout,
        onTimeout: () => DiagnosticsLog.instance.event(
          'WORKOUT',
          'No start signal after ${startTimeout.inSeconds}s, continuing',
        ),
      );
      if (cancelled()) return;
    } catch (_) {
      if (!cancelled()) finish();
      return;
    }

    final now = clock();
    _startTime = now;
    _runningSince = now;
    _lastTick = now;
    state = RunState.running;
    voice.start();
    await _applyInitialTarget(t);
    if (state != RunState.running) return;
    _armKick(coasting: true);
    _dataSub = dev.data.listen(_onData);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    WorkoutBackground.update(title, l10n.workoutStarted);
    notifyListeners();
  }

  Future<void> _applyInitialTarget(Treadmill t) async {
    if (program != null) {
      _applySegment(0);
    } else {
      await _command(_gentleSpeed);
    }
    _watchFrom = clock().add(_beltGrace);
  }

  void _onData(TreadmillData d) {
    final now = clock();
    final sinceData = _lastDataAt == null
        ? 0.0
        : now.difference(_lastDataAt!).inMilliseconds / 1000;
    _lastDataAt = now;
    // The treadmill may have kept counting while disconnected: count it on reconnect.
    final counting = state == RunState.running || pausedByDisconnect;

    // Back from suspension: make up as much as the treadmill's time counter advanced
    // (if it stopped meanwhile, its counter stopped too, so nothing is overcounted).
    if (state == RunState.running && sinceData > _gapThreshold) {
      final e = d.elapsedS;
      final last = _lastDeviceElapsed;
      final double ran;
      if (e != null && last != null && e >= last) {
        ran = (e - last).toDouble().clamp(0.0, sinceData);
      } else {
        // Treadmill doesn't report time: count the whole gap if still moving, else none.
        ran = (d.speedKmh ?? 0) >= 0.5 ? sinceData : 0;
      }
      _creditGap(ran);
    }
    if (d.elapsedS != null) _lastDeviceElapsed = d.elapsedS;

    final dist = d.totalDistanceM;
    if (dist != null) {
      if (counting && _lastDeviceDist != null) {
        final delta = dist - _lastDeviceDist!;
        // Jumps above 25 km/h are counter resets/corrupt data.
        final maxDelta = 7 * (sinceData < 1 ? 1 : sinceData) + 100;
        // A counter stuck at 0 must not disable the speed-based estimate: trust
        // it only once it moves. The first step covers metres already estimated.
        if (delta > 0 && delta <= maxDelta) {
          if (_usingDeviceDist) {
            distanceM += delta;
            elevationM += delta * (incline / 100);
          } else if (delta > distanceM) {
            elevationM += (delta - distanceM) * (incline / 100);
            distanceM = delta.toDouble();
          }
          _usingDeviceDist = true;
        }
      }
      _lastDeviceDist = dist;
    }
    final st = d.steps;
    if (st != null) {
      if (counting && _lastDeviceSteps != null) {
        final delta = st - _lastDeviceSteps!;
        // Like the distance: a counter stuck at 0 must not disable the estimate.
        if (delta > 0 && delta < 1000) {
          if (_usingDeviceSteps) {
            steps += delta;
          } else {
            // The first move replaces what was estimated so far.
            steps = delta.toDouble();
            _usingDeviceSteps = true;
          }
          _lastStepAt = now;
          if (_usingDeviceDist) _rememberCounters();
        }
      }
      _lastDeviceSteps = st;
    }
  }

  /// Whether steps come from an estimate rather than the treadmill's counter
  bool get stepsEstimated => !_usingDeviceSteps && !_countersKnown;

  void _tick() {
    if (state == RunState.paused) {
      _resumeIfBeltRestarted(clock());
      notifyListeners();
      return;
    }
    if (state != RunState.running) return;

    // Auto-pause if the treadmill disconnected (stop counting time and distance).
    if (dev.treadmill == null) {
      if (coolingDown) {
        finish();
        return;
      }
      // If it dropped while suspended, the counters can't be read: count the gap at
      // the last speed (max 1 hour).
      if (_pendingGap > 0) _creditGap(_pendingGap.clamp(0, 3600).toDouble());
      _pauseClock();
      state = RunState.paused;
      pausedByDisconnect = true;
      _autosave();
      HapticFeedback.heavyImpact();
      notifyListeners();
      return;
    }

    final now = clock();
    var dt = now.difference(_lastTick ?? now).inMilliseconds / 1000;
    _lastTick = now;
    elapsed = _elapsedNow();
    if (dt <= _gapThreshold) {
      _kickIfStalled(now);
      _watchBelt(now);
      if (state != RunState.running) return;
      _followRamp(now);
      if (state != RunState.running) return;
    }
    if (dt > _gapThreshold) {
      // The app was suspended. Don't estimate distance here; _onData makes it up
      // when counters arrive (if it disconnects first, at the last speed above).
      final dataAlreadyBack =
          _lastDataAt != null &&
          now.difference(_lastDataAt!).inMilliseconds / 1000 < dt;
      if (!dataAlreadyBack) _pendingGap = dt;
      dt = 0;
    }

    final v = speed;
    if (dt > 0) {
      _lastV = v;
      _lastInc = incline;
    }
    if (!_usingDeviceDist && !_countersKnown) {
      distanceM += v / 3.6 * dt;
      elevationM += v / 3.6 * dt * (incline / 100);
    }
    if (_someoneWalking(now)) kcal += _kcalPerSec(v, incline) * dt;
    if (!_usingDeviceSteps && !_countersKnown && v >= 0.5) {
      steps += v / 3.6 * dt / strideLengthM(settings.heightCm, v);
    }
    if (v > maxSpeed) maxSpeed = v;
    final h = hr;
    if (h != null && h > 0) {
      _hrSum += h * dt;
      _hrWeight += dt;
      if (h > _maxHr) _maxHr = h;
    }
    while (elapsed >= _nextSampleAt) {
      speedSamples.add(v);
      hrSamples.add(h ?? 0);
      _nextSampleAt += 5;
    }
    if (elapsed - _lastSavedAt >= 5) {
      _lastSavedAt = elapsed;
      _autosave();
      WorkoutBackground.update(
        title,
        '${fmtDuration(elapsed)} · ${(distanceM / 1000).toStringAsFixed(2)} km · ${kcal.round()} kcal',
      );
    }

    if (coolingDown) {
      notifyListeners();
      return;
    }
    if (program != null) {
      var acc = 0, idx = program!.segments.length;
      for (var i = 0; i < program!.segments.length; i++) {
        acc += program!.segments[i].durationSec;
        if (elapsed < acc) {
          idx = i;
          break;
        }
      }
      if (idx >= program!.segments.length) {
        _coolDown();
        return;
      }
      final changed = idx != segmentIndex;
      final before = currentSegment;
      if (changed) _applySegment(idx);
      if (changed && idx > 0) {
        if (settings.beeps) beep(long: true);
        voice.segmentChanged(before);
      } else if (segmentRemaining <= 3) {
        HapticFeedback.mediumImpact();
        if (settings.beeps) beep();
      }
    } else {
      final done = switch (goal.type) {
        GoalType.none => false,
        GoalType.time => elapsed >= goal.value * 60,
        GoalType.distance => distanceM >= goal.value * 1000,
        GoalType.calories => kcal >= goal.value,
      };
      if (done) {
        _coolDown();
        return;
      }
    }
    voice.tick();
    notifyListeners();
  }

  void _pauseClock() {
    if (_runningSince != null) {
      _accumSec += clock().difference(_runningSince!).inMilliseconds / 1000;
      _runningSince = null;
    }
    elapsed = _accumSec.floor();
  }

  void _resumeClock() {
    _runningSince = clock();
    _lastTick = _runningSince;
  }

  /// Add [sec] suspended seconds using the pre-suspension speed and incline.
  void _creditGap(double sec) {
    _pendingGap = 0;
    if (sec <= 0 || _lastV < 0.5) return;
    if (!_usingDeviceDist && !_countersKnown) {
      distanceM += _lastV / 3.6 * sec;
      elevationM += _lastV / 3.6 * sec * (_lastInc / 100);
    }
    if (!_countersKnown || _usingDeviceSteps) {
      kcal += _kcalPerSec(_lastV, _lastInc) * sec;
    }
    if (!_usingDeviceSteps && !_countersKnown) {
      steps += _lastV / 3.6 * sec / strideLengthM(settings.heightCm, _lastV);
    }
  }

  /// ACSM metabolic equations – calories based on your weight
  double _kcalPerSec(double kmh, double inclinePct) {
    if (kmh < 0.5) return 0;
    final v = kmh * 1000 / 60; // m/min
    final g = inclinePct / 100;
    final vo2 = kmh < 8
        ? 0.1 * v + 1.8 * v * g + 3.5
        : 0.2 * v + 0.9 * v * g + 3.5;
    return vo2 * settings.weightKg / 1000 * 5 / 60;
  }

  void _applySegment(int i) {
    segmentIndex = i;
    final s = program!.segments[i];
    HapticFeedback.heavyImpact();
    final v = s.speed * _effort;
    if (_rampGoal != null && v > targetSpeed) {
      _rampGoal = v; // still warming up after a pause: keep climbing gently
    } else {
      _rampGoal = null;
      _command(v);
      if (i > 0) _armKick();
    }
    setIncline(s.incline);
  }

  /// [coasting]: the belt may still be slowing down by itself (start, resume), so
  /// a falling speed only counts as the user's choice once it has risen again.
  void _armKick({DateTime? at, bool coasting = false}) {
    final now = at ?? clock();
    _kickUntil = now.add(const Duration(seconds: 20));
    _lastKick = now;
    _kickLow = null;
    _kickPeak = !coasting && speed >= 0.5 && speed < targetSpeed ? speed : null;
    beltNotMoving = false;
  }

  /// Sends a speed chosen by the app itself (program, ramp, slow-down).
  Future<void> _command(double v) async {
    final t = dev.treadmill;
    if (t == null) return;
    targetSpeed = _allowed(v);
    _lastCommand = clock();
    _offSpeed = null;
    notifyListeners();
    // A paused belt gets its speed when it resumes.
    if (state != RunState.paused) await t.setSpeed(targetSpeed);
  }

  /// [v] within what the treadmill can do and the user's own limit.
  double _allowed(double v) {
    final t = dev.treadmill;
    final most = min(settings.speedLimit, t?.maxSpeed ?? settings.speedLimit);
    final least = min(t?.minSpeed ?? 0.0, most);
    return double.parse(v.clamp(least, most).toStringAsFixed(1));
  }

  /// The speed [s] will really get: limits and a slowed-down program included.
  double effectiveSpeed(Segment s) => _allowed(s.speed * _effort);

  /// The speed was changed on the treadmill's console: follow it, never fight it.
  void _adoptConsoleSpeed(double v) {
    DiagnosticsLog.instance.event(
      'WORKOUT',
      'Console speed adopted: $targetSpeed -> $v km/h',
    );
    targetSpeed = double.parse(v.toStringAsFixed(1));
    _kickUntil = null;
    _rampGoal = null;
    _offSpeed = null;
    _noteEffort();
  }

  /// In a program, a slower speed also applies to the next segments.
  void _noteEffort() {
    final s = currentSegment;
    if (s != null && s.speed > 0) {
      _effort = (targetSpeed / s.speed).clamp(0.3, 1.0);
      if (_effort < 0.95) voice.slowedDown();
    }
  }

  static const _beltGrace = Duration(seconds: 12);

  /// Detects what the user does on the treadmill's console: belt stopped, or
  /// another speed held for a few seconds.
  void _watchBelt(DateTime now) {
    final v = speed;
    if (v >= 0.5) {
      _beltMoved = true;
      _beltZeroSince = null;
    } else if (_beltMoved && !now.isBefore(_watchFrom ?? now)) {
      _beltZeroSince ??= now;
      if (now.difference(_beltZeroSince!).inSeconds >= 3) {
        _pauseByBelt();
        return;
      }
    }

    if (_kickUntil != null ||
        coolingDown ||
        v < 0.5 ||
        (v - targetSpeed).abs() <= 0.3) {
      _offSpeed = null;
      return;
    }
    if (_offSpeed == null || (v - _offSpeed!).abs() > 0.15) {
      _offSpeed = v;
      _offSince = now;
    } else if (now.difference(_offSince!).inSeconds >= 3 &&
        now.difference(_lastCommand ?? _offSince!).inSeconds >= 6) {
      _adoptConsoleSpeed(v);
    }
  }

  void _pauseByBelt() {
    DiagnosticsLog.instance.event('WORKOUT', 'Belt stopped at the treadmill');
    if (coolingDown) {
      finish();
      return;
    }
    _pauseClock();
    state = RunState.paused;
    pausedByBelt = true;
    _beltBackSince = null;
    _kickUntil = null;
    _rampGoal = null;
    _autosave();
    HapticFeedback.heavyImpact();
    voice.paused();
    notifyListeners();
  }

  /// Belt restarted from the console: count again, without sending any command.
  void _resumeIfBeltRestarted(DateTime now) {
    if (!pausedByBelt || dev.treadmill == null || speed < 0.5) {
      _beltBackSince = null;
      return;
    }
    _beltBackSince ??= now;
    if (now.difference(_beltBackSince!).inSeconds < 2) return;
    _resetSafety();
    targetSpeed = double.parse(speed.toStringAsFixed(1));
    state = RunState.running;
    _resumeClock();
    voice.resumed();
  }

  /// Climbs back after a pause, or slows down at the end, one step at a time.
  void _followRamp(DateTime now) {
    final since = now.difference(_lastCommand ?? now).inSeconds;
    if (coolingDown) {
      if (speed <= _gentleSpeed || now.isAfter(_coolUntil!)) {
        finish();
      } else if (since >= 2) {
        _command(_slower(targetSpeed));
      }
      return;
    }
    final goal = _rampGoal;
    if (goal == null) return;
    if (targetSpeed >= goal) {
      _rampGoal = null;
    } else if ((speed - targetSpeed).abs() <= 0.3 && since >= 3) {
      _command(targetSpeed + 1 < goal ? targetSpeed + 1 : goal);
      _armKick(at: now);
    }
  }

  static double _slower(double v) => v - 1 > 2.5 ? v - 1 : 2.5;

  /// Goal or program done: slow down, then stop. The user can still stop at once.
  void _coolDown() {
    final t = dev.treadmill;
    if (t == null || !t.controllable || speed <= _gentleSpeed + 0.5) {
      finish();
      return;
    }
    coolingDown = true;
    _coolUntil = clock().add(const Duration(seconds: 40));
    _kickUntil = null;
    _rampGoal = null;
    HapticFeedback.heavyImpact();
    voice.coolingDown();
    _command(_slower(speed < targetSpeed ? speed : targetSpeed));
  }

  /// For tests: open the speed/incline resend window at [at] and step it.
  @visibleForTesting
  void debugArmKick(DateTime at) => _armKick(at: at);
  @visibleForTesting
  void debugKick(DateTime now) => _kickIfStalled(now);
  @visibleForTesting
  void debugTick() => _tick();

  @visibleForTesting
  void debugData(TreadmillData d) => _onData(dev.last = d);

  /// If the treadmill hasn't reached the target speed (and incline) within 20 s
  /// of Start/Resume/segment change, resends the command every 3 s. Many treadmills
  /// ignore commands during their own countdown and start at minimum speed.
  /// Stops once the target is reached, so it won't fight later console
  /// adjustments. Shows a warning if the treadmill is still stopped after 20 s.
  void _kickIfStalled(DateTime now) {
    final t = dev.treadmill;
    if (speed >= 0.5) beltNotMoving = false;
    final until = _kickUntil;
    if (until == null || t == null || targetSpeed <= 0) return;

    final reportedIncline = dev.last.inclinePct;
    final speedOk = (speed - targetSpeed).abs() <= 0.3;
    final inclineOk =
        !t.supportsIncline ||
        reportedIncline == null ||
        (reportedIncline - targetIncline).abs() <= 0.5;
    if (speedOk && inclineOk) {
      _kickUntil = null;
      return;
    }
    // Slowed down (or stopped) on the console while speeding up: obey the console.
    final v = speed;
    if (v < targetSpeed) {
      final peak = _kickPeak;
      if (peak == null) {
        if (_kickLow == null || v < _kickLow!) _kickLow = v;
        if (v > _kickLow! + 0.2) _kickPeak = v;
      } else if (v > peak) {
        _kickPeak = v;
      } else if (v < peak - 0.25) {
        _kickUntil = null;
        _rampGoal = null;
        if (v >= 0.5) _adoptConsoleSpeed(v);
        return;
      }
    }
    if (now.isBefore(until)) {
      if (t.controllable && now.difference(_lastKick ?? now).inSeconds >= 3) {
        _lastKick = now;
        if (!speedOk) t.setSpeed(targetSpeed);
        if (!inclineOk) t.setIncline(targetIncline);
      }
    } else {
      if (speed < 0.5) beltNotMoving = true;
      _kickUntil = null;
    }
  }

  /// Speed chosen by the user in the app.
  Future<void> setSpeed(double v) {
    // While slowing down at the end, only a lower speed is accepted.
    if (coolingDown && v > targetSpeed) return Future.value();
    _rampGoal = null;
    _kickLow = _kickPeak = null;
    final sent = _command(v);
    _noteEffort();
    return sent;
  }

  Future<void> setIncline(double v) async {
    final t = dev.treadmill;
    if (t == null) return;
    targetIncline = double.parse(
      v.clamp(t.minIncline, t.maxIncline).toStringAsFixed(1),
    );
    notifyListeners();
    await t.setIncline(targetIncline);
  }

  void nudgeSpeed(int dir) => setSpeed(targetSpeed + dir * settings.speedStep);
  void nudgeIncline(int dir) => setIncline(targetIncline + dir);

  /// Pause / resume. Can't resume if the treadmill isn't connected (returns false).
  Future<bool> togglePause() async {
    final t = dev.treadmill;
    if (state == RunState.running) {
      if (coolingDown) {
        finish();
        return true;
      }
      // Pausing halfway up the ramp: remember the speed being climbed to.
      targetSpeed = _rampGoal ?? targetSpeed;
      _rampGoal = null;
      _kickUntil = null;
      _pauseClock();
      state = RunState.paused;
      _autosave();
      voice.paused();
      notifyListeners();
      await t?.pause();
      return true;
    }
    if (state == RunState.paused) {
      if (t == null) return false;
      // Never back to full speed at once: restart gently, then climb. After a lost
      // connection the belt may still be running: carry on from its speed.
      final goal = targetSpeed;
      final from = pausedByDisconnect && speed > _gentleSpeed
          ? speed
          : _gentleSpeed;
      _resetSafety();
      pausedByDisconnect = false;
      state = RunState.running;
      _resumeClock();
      targetSpeed = goal < from ? goal : from;
      _rampGoal = goal > targetSpeed ? goal : null;
      _watchFrom = clock().add(_beltGrace);
      _armKick(coasting: true);
      voice.resumed();
      notifyListeners();
      await t.start();
      if (state != RunState.running) return true;
      await _command(targetSpeed);
      if (targetIncline != 0) await t.setIncline(targetIncline);
      return true;
    }
    return false;
  }

  WorkoutSession? _snapshot() {
    if (_startTime == null) return null;
    return WorkoutSession(
      id: _startTime!.microsecondsSinceEpoch.toString(),
      start: _startTime!,
      title: title,
      durationSec: elapsed,
      distanceKm: distanceM / 1000,
      kcal: kcal,
      maxSpeed: maxSpeed,
      avgHr: _hrWeight > 0 ? (_hrSum / _hrWeight).round() : null,
      maxHr: _maxHr > 0 ? _maxHr : null,
      elevationM: elevationM,
      steps: steps.round(),
      stepsEstimated: stepsEstimated,
      speedSamples: List.of(speedSamples),
      hrSamples: List.of(hrSamples),
      // Stopping a little early still counts, giving up at the start does not.
      programId: program != null && elapsed >= program!.totalSec * 0.7
          ? program!.id
          : null,
    );
  }

  /// Writes the ongoing workout to the phone so it survives the app being killed.
  void _autosave() {
    if (state != RunState.running && state != RunState.paused) return;
    if (state == RunState.running) elapsed = _elapsedNow();
    final s = _snapshot();
    if (s == null || s.durationSec < 1) return;
    prefs.setString(_mine(_kActiveWorkout), jsonEncode(s.toJson()));
  }

  void _clearAutosave() => prefs.remove(_mine(_kActiveWorkout));

  /// Finishes, saves and returns the session (doesn't save if too short).
  WorkoutSession? finish() {
    if (state == RunState.idle) return null;
    if (state == RunState.running) _pauseClock();
    _timer?.cancel();
    _dataSub?.cancel();
    dev.keepAlive = false;
    dev.treadmill?.stop();
    WakelockPlus.disable().catchError((_) {});
    WorkoutBackground.stop();
    WorkoutSession? s;
    if (elapsed >= 20) {
      s = _snapshot();
      if (s != null) history.add(s);
    }
    _clearAutosave();
    voice.finished(s);
    lastFinished = s;
    state = RunState.idle;
    targetSpeed = 0;
    targetIncline = 0;
    pausedByDisconnect = false;
    _kickUntil = null;
    _resetSafety();
    notifyListeners();
    return s;
  }

  WorkoutSession? lastFinished;

  // ---------------- recovery ----------------

  /// Workout left unfinished in the previous run (the app was closed).
  WorkoutSession? get recoverable {
    if (active) return null;
    final raw = prefs.getString(_mine(_kActiveWorkout));
    if (raw == null) return null;
    try {
      final s = WorkoutSession.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      return s.durationSec >= 20 ? s : null;
    } catch (_) {
      return null;
    }
  }

  void resolveRecovery({required bool save}) {
    final s = recoverable;
    if (save && s != null) history.importMany([s]);
    _clearAutosave();
    notifyListeners();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    _dataSub?.cancel();
    super.dispose();
  }
}
