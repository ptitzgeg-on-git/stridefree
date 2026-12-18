// The coach's voice: decides what to say and when, from recorded phrases
// (assets/coach). Never two phrases at once, and silence more often than not.
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'cue.dart';
import 'models.dart';
import 'state.dart';

/// From this speed on, most people run.
const runningSpeed = 6.8;

class CoachVoice {
  final WorkoutController wc;
  CoachVoice(this.wc);

  /// id -> what is said and how long it lasts. Only the phrases that exist.
  static Map<String, ({String text, int ms})> phrases = const {};

  static Future<void> load() async {
    try {
      final raw =
          jsonDecode(await rootBundle.loadString('assets/coach/phrases.json'))
              as Map<String, dynamic>;
      phrases = {
        for (final e in raw.entries)
          e.key: (
            text: (e.value as List)[0] as String,
            ms: (e.value[1] as num).toInt(),
          ),
      };
    } catch (_) {
      phrases = const {}; // built without the recordings: a silent coach
    }
  }

  /// What is being said, for the screen; null when silent.
  String? get line {
    final until = _lineUntil;
    return until == null || wc.time.isAfter(until) ? null : _line;
  }

  String? _line;
  DateTime? _lineUntil, _busyUntil;

  /// Time since the last phrase, in workout seconds.
  int _lastAt = 0;
  int _warned = -1; // step whose end has been announced
  int _km = 0;
  int _hardFor = 0, _hardSaidAt = 0;
  int _drinkAt = 0;
  final _once = <String>{};
  final _turn = <String, int>{};

  bool get _enabled => wc.settings.coachVoice && phrases.isNotEmpty;
  bool get _busy => _busyUntil != null && wc.time.isBefore(_busyUntil!);

  /// Says [ids] in a row. [now] cuts what was being said.
  void _say(List<String?> ids, {bool now = false}) {
    if (!_enabled) return;
    final found = [
      for (final id in ids)
        if (phrases.containsKey(id)) id!,
    ];
    if (found.isEmpty) return;
    final at = now || !_busy ? wc.time : _busyUntil!;
    final ms = found.fold(0, (a, id) => a + phrases[id]!.ms + 150);
    _busyUntil = at.add(Duration(milliseconds: ms));
    _line = [for (final id in found) phrases[id]!.text].join(' ');
    _lineUntil = _busyUntil!.add(const Duration(seconds: 2));
    _lastAt = wc.elapsed;
    say(found, now: now);
  }

  /// The next phrase of a family (`calme` -> calme_1, calme_2…). Starts
  /// somewhere else every day, so that workouts don't all sound the same.
  String? _next(String family, {String? except}) {
    final all = [
      for (final id in phrases.keys)
        if (id != except && RegExp('^${family}_\\d+\$').hasMatch(id)) id,
    ];
    if (all.isEmpty) return null;
    final i = _turn[family] ?? DateTime.now().day;
    _turn[family] = i + 1;
    return all[i % all.length];
  }

  static String _speedId(double v) => 'v_${(v * 10).round()}';

  static const _themes = {
    'walk': 'theme_marche',
    'easy': 'theme_facile',
    'alternate': 'theme_alterne',
    'intervals': 'theme_fractionne',
    'long': 'theme_longue',
    'recovery': 'theme_recup',
    'fiveK': 'theme_cinq',
  };

  // ---- what happens during a workout ----

  /// The belt starts.
  void start() {
    _lineUntil = _busyUntil = null;
    _lastAt = _km = _hardFor = _hardSaidAt = _drinkAt = 0;
    _warned = -1;
    _once.clear();
    if (wc.program == null) return _say(['debut_libre'], now: true);
    // 'debut_1' does not say "welcome back".
    final hello = wc.history.sessions.isEmpty ? 'debut_1' : _next('debut');
    _say([hello, _themes[wc.program!.theme]], now: true);
  }

  /// Every second while the belt runs. The controller has already handled the
  /// change of step, if any.
  void tick() {
    if (!_enabled || wc.coolingDown) return;
    final p = wc.program;
    final left = p == null ? 1 << 20 : wc.segmentRemaining;
    if (_announceChange(left)) return;
    // Nothing that could run into the announcement or the countdown beeps.
    if (_busy || left < 17) return;
    if (_landmark(left)) return;
    _chat(left);
  }

  /// Ten seconds before a change of speed.
  bool _announceChange(int left) {
    final seg = wc.currentSegment;
    if (seg == null || left > 10) return false;
    if (_warned == wc.segmentIndex) return true;
    _warned = wc.segmentIndex;
    // Too late (the app was in the background) or too short a step.
    if (left < 8 || seg.durationSec < 25) return true;
    final next = wc.nextSegment;
    final now = wc.effectiveSpeed(seg);
    final then = next == null ? 0.0 : wc.effectiveSpeed(next);
    if (next == null) {
      _say(['bientot_fin'], now: true);
    } else if (then > now) {
      _say([_next('bientot_vite')], now: true);
    } else if (now - then >= 1) {
      _say([_next('bientot_lent')], now: true);
    }
    return true;
  }

  /// The efforts of an interval workout: its fastest steps, if there are
  /// several. Empty for the other programs.
  List<int> get _efforts {
    final s = wc.program!.segments;
    final top = wc.program!.maxSpeed;
    final out = [
      for (final (i, x) in s.indexed)
        if (x.speed == top) i,
    ];
    return out.length >= 3 ? out : const [];
  }

  /// A new step has begun.
  void segmentChanged(Segment? from) {
    final seg = wc.currentSegment;
    if (seg == null || from == null) return;
    final before = wc.effectiveSpeed(from), v = wc.effectiveSpeed(seg);
    if (v == before) return;
    final efforts = _efforts;
    final n = efforts.indexOf(wc.segmentIndex);
    final ended = efforts.indexOf(wc.segmentIndex - 1);
    final String? what;
    if (v > before) {
      what = n >= 0 && n == efforts.length - 1
          ? _next('dernier')
          : before < runningSpeed && v >= runningSpeed && _once.add('course')
          ? 'course'
          : _next('vite');
    } else {
      what = before >= runningSpeed && v < runningSpeed && _once.add('marche')
          ? 'marche'
          : v < 3.0 || wc.nextSegment == null
          ? _next('retour')
          : before >= runningSpeed || ended >= 0
          ? _next('lent')
          : null; // the end of a wave while walking: the speed is enough
    }
    final toGo = ended < 0 || v > before ? 0 : efforts.length - ended - 1;
    _say([
      what,
      _speedId(v),
      if (seg.durationSec >= 40 && toGo >= 2 && toGo <= 4) 'efforts_$toGo',
    ], now: true);
  }

  /// Things worth telling once: kilometres, half-way, time left.
  bool _landmark(int left) {
    bool once(String key, List<String?> ids) {
      if (!_once.add(key)) return false;
      _say(ids);
      return _busy;
    }

    final km = (wc.distanceM / 1000).floor();
    if (km > _km) {
      _km = km;
      _say(['km_$km']);
      if (_busy) return true;
    }
    if (wc.elapsed >= 8 && wc.elapsed < 60 && wc.program != null) {
      if (once('chauffe', [_next('chauffe')])) return true;
    }
    final total = wc.program?.totalSec;
    if (total != null && total >= 15 * 60) {
      final toGo = total - wc.elapsed;
      if (toGo <= 300 && toGo > 270) {
        if (once('five', ['cinq_minutes'])) return true;
      }
    }
    final progress = wc.progress ?? 0;
    if (progress >= 0.5 && progress < 0.6 && wc.elapsed >= 300) {
      if (once('half', [_next('moitie')])) return true;
    }
    final seg = wc.currentSegment;
    if (seg != null && wc.effectiveSpeed(seg) >= runningSpeed) {
      final i = wc.segmentIndex;
      if (seg.durationSec >= 480 && left <= 120 && left > 110) {
        if (once('120/$i', ['reste_120'])) return true;
      } else if (seg.durationSec >= 180 && left <= 60 && left > 50) {
        if (once('60/$i', [_next('reste_60')])) return true;
      } else if (seg.durationSec >= 80 && left <= 30 && left > 24) {
        if (once('30/$i', [_next('reste_30')])) return true;
      }
    }
    return false;
  }

  /// Encouragement, technique, breathing: one phrase every minute or two.
  void _chat(int left) {
    final hr = wc.hr;
    // Above 92 % of the maximum heart rate for half a minute.
    _hardFor = hr != null && hr > wc.settings.maxHr * 0.92 ? _hardFor + 1 : 0;
    if (_hardFor >= 30 && wc.elapsed - _hardSaidAt > 300) {
      _hardFor = 0;
      _hardSaidAt = wc.elapsed;
      return _say(['trop_dur']);
    }

    final quiet = wc.elapsed - _lastAt;
    final seg = wc.currentSegment;
    final v = seg == null ? wc.targetSpeed : wc.effectiveSpeed(seg);
    final inEffort = seg != null && _efforts.contains(wc.segmentIndex);
    if (inEffort && seg.durationSec <= 90) {
      // A short effort: one push, half-way through.
      if (quiet >= 8 &&
          left <= seg.durationSec ~/ 2 + 6 &&
          _once.add('push/${wc.segmentIndex}')) {
        _say([_next('effort')]);
      }
      return;
    }
    if (quiet < (wc.program == null ? 150 : 75)) {
      // Just after a run, a word about breathing.
      final i = wc.segmentIndex;
      if (seg != null &&
          quiet >= 15 &&
          i > 0 &&
          left > 25 &&
          wc.program!.segments[i - 1].speed >= runningSpeed &&
          v < runningSpeed &&
          _once.add('recup/$i')) {
        _say([_next('recup')]);
      }
      return;
    }
    // Not just before the end.
    final total = wc.program?.totalSec ?? 1 << 20;
    if (wc.elapsed - _drinkAt >= 720 && total - wc.elapsed > 300) {
      _drinkAt = wc.elapsed;
      return _say(['boire']);
    }
    final family = v >= runningSpeed
        ? const ['effort', 'geste', 'calme']
        : const ['calme', 'geste'];
    final i = _turn['chat'] ?? 0;
    _turn['chat'] = i + 1;
    // Not "the break is coming" in the middle of a long run.
    _say([_next(family[i % family.length], except: 'effort_6')]);
  }

  /// The user chose a slower speed than the program's.
  void slowedDown() {
    if (wc.state == RunState.running && _once.add('slower')) {
      _say(['allure_baissee'], now: true);
    }
  }

  void paused() => _say(['pause'], now: true);
  void resumed() => _say(['reprise'], now: true);

  /// The program is over, the belt slows down by itself.
  void coolingDown() => _say(['ralentit_fin'], now: true);

  /// [s] has just been added to the history (null: too short to be kept).
  void finished(WorkoutSession? s) {
    if (!_enabled) return;
    if (s == null || s.durationSec < 300) {
      hush();
      return;
    }
    final others = wc.history.sessions.where((x) => x.id != s.id);
    final record =
        others.length >= 3 && others.every((x) => x.distanceKm < s.distanceKm);
    final km = wc.history.thisWeekKm().fold(0.0, (a, b) => a + b);
    final steps = wc.history.thisWeekSteps().fold(0.0, (a, b) => a + b).round();
    final done = wc.settings.weekDone;
    _say([
      _next('fin'),
      if (done(km, steps) && !done(km - s.distanceKm, steps - (s.steps ?? 0)))
        'fin_semaine'
      else if (record)
        'fin_record',
      'fin_etire',
    ]);
  }
}
