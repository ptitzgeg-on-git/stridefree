// The coach: a plan of several weeks for one goal, and where the user is in it.
// Nothing is stored but the choices (goal, days, level): what has been done is
// read from the history, so it follows the profile to another phone.
import 'dart:math';

import 'package:flutter/material.dart';

import 'l10n.dart';
import 'models.dart';

enum CoachGoal { weight, breath, fiveK }

enum CoachKind { walk, easy, alternate, intervals, long, recovery, fiveK }

/// The stripe of each kind of session, the same everywhere.
Color kindColor(CoachKind k) => switch (k) {
  CoachKind.walk => const Color(0xFF12A594),
  CoachKind.easy => const Color(0xFF5BA613),
  CoachKind.alternate => const Color(0xFF2F80ED),
  CoachKind.intervals => const Color(0xFFF2541B),
  CoachKind.long => const Color(0xFF8B5CF6),
  CoachKind.recovery => const Color(0xFF94A3A0),
  CoachKind.fiveK => const Color(0xFFE5A100),
};

String kindName(CoachKind k) => switch (k) {
  CoachKind.walk => l10n.kindWalk,
  CoachKind.easy => l10n.kindEasy,
  CoachKind.alternate => l10n.kindAlternate,
  CoachKind.intervals => l10n.kindIntervals,
  CoachKind.long => l10n.kindLong,
  CoachKind.recovery => l10n.kindRecovery,
  CoachKind.fiveK => l10n.kindFiveK,
};

String kindHelp(CoachKind k) => switch (k) {
  CoachKind.walk => l10n.kindWalkHelp,
  CoachKind.easy => l10n.kindEasyHelp,
  CoachKind.alternate => l10n.kindAlternateHelp,
  CoachKind.intervals => l10n.kindIntervalsHelp,
  CoachKind.long => l10n.kindLongHelp,
  CoachKind.recovery => l10n.kindRecoveryHelp,
  CoachKind.fiveK => l10n.kindFiveKHelp,
};

String goalName(CoachGoal g) => switch (g) {
  CoachGoal.weight => l10n.goalWeight,
  CoachGoal.breath => l10n.goalBreath,
  CoachGoal.fiveK => l10n.goalFiveK,
};

class CoachSession {
  final int week, index; // from 0
  final CoachKind kind;
  final WorkoutProgram program;
  const CoachSession(this.week, this.index, this.kind, this.program);
  String get id => program.id;
}

class CoachPlan {
  final CoachGoal goal;

  /// Sessions a week (2 to 5) and 0 beginner, 1 regular, 2 sporty.
  final int days, level;

  /// km/h added to the efforts, from what the user answered after each session.
  final double pace;

  CoachPlan(this.goal, {this.days = 3, this.level = 0, this.pace = 0});

  /// Run, walk and repetitions, from one minute at a time to 25 minutes in a row.
  static const _steps = [
    (8, 60, 90),
    (7, 90, 90),
    (6, 120, 90),
    (5, 180, 90),
    (4, 300, 120),
    (3, 480, 120),
    (2, 720, 120),
    (2, 900, 120),
    (1, 1500, 0),
  ];

  /// Those who already run skip the first steps towards 5 km.
  int get weeks => goal == CoachGoal.fiveK ? _steps.length - 2 * level : 8;

  List<CoachKind> get _week => switch ((goal, days)) {
    (CoachGoal.weight, 2) => const [CoachKind.alternate, CoachKind.long],
    (CoachGoal.weight, 3) => const [
      CoachKind.walk,
      CoachKind.alternate,
      CoachKind.long,
    ],
    (CoachGoal.weight, 4) => const [
      CoachKind.walk,
      CoachKind.intervals,
      CoachKind.recovery,
      CoachKind.long,
    ],
    (CoachGoal.weight, _) => const [
      CoachKind.walk,
      CoachKind.intervals,
      CoachKind.recovery,
      CoachKind.alternate,
      CoachKind.long,
    ],
    (CoachGoal.breath, 2) => const [CoachKind.intervals, CoachKind.long],
    (CoachGoal.breath, 3) => const [
      CoachKind.easy,
      CoachKind.intervals,
      CoachKind.long,
    ],
    (CoachGoal.breath, 4) => const [
      CoachKind.easy,
      CoachKind.intervals,
      CoachKind.recovery,
      CoachKind.long,
    ],
    (CoachGoal.breath, _) => const [
      CoachKind.easy,
      CoachKind.intervals,
      CoachKind.recovery,
      CoachKind.alternate,
      CoachKind.long,
    ],
    (CoachGoal.fiveK, 2) => const [CoachKind.alternate, CoachKind.long],
    (CoachGoal.fiveK, 3) => const [
      CoachKind.alternate,
      CoachKind.walk,
      CoachKind.long,
    ],
    (CoachGoal.fiveK, 4) => const [
      CoachKind.alternate,
      CoachKind.recovery,
      CoachKind.intervals,
      CoachKind.long,
    ],
    (CoachGoal.fiveK, _) => const [
      CoachKind.alternate,
      CoachKind.walk,
      CoachKind.intervals,
      CoachKind.recovery,
      CoachKind.long,
    ],
  };

  late final List<List<CoachSession>> sessions = [
    for (var w = 0; w < weeks; w++)
      [
        for (final (i, k) in _week.indexed)
          _session(
            w,
            i,
            goal == CoachGoal.fiveK && w == weeks - 1 && i == _week.length - 1
                ? CoachKind.fiveK
                : k,
          ),
      ],
  ];

  Iterable<CoachSession> get all => sessions.expand((w) => w);

  static String _idOf(CoachGoal g, int week, int index) =>
      'coach_${g.name}_w${week + 1}_s${index + 1}';

  CoachSession _session(int w, int i, CoachKind k) => CoachSession(
    w,
    i,
    k,
    WorkoutProgram(
      id: _idOf(goal, w, i),
      name: l10n.coachSessionTitle(w + 1, kindName(k)),
      description: kindHelp(k),
      builtIn: true,
      theme: k.name,
      segments: _segments(w, k),
    ),
  );

  // ---- speeds, in half km/h, within what a home treadmill does ----

  static double _round(double v) => (v * 2).round() / 2;
  double get _stroll => const [4.0, 4.5, 5.0][level];
  double get _brisk =>
      _round((const [5.0, 5.5, 6.0][level] + pace).clamp(4.5, 6.5));
  double get _run =>
      _round((const [7.0, 8.0, 9.0][level] + pace).clamp(7.0, 11.0));
  double get _fast => min(12, _run + const [1.0, 1.5, 2.0][level]);

  List<Segment> _segments(int w, CoachKind k) {
    final progress = weeks == 1 ? 1.0 : w / (weeks - 1);
    // Every fourth week is lighter: that is when the body catches up.
    final lighter = w % 4 == 3 && w != weeks - 1;
    int minutes(num from, num to) {
      final m = (from + (to - from) * progress) * (lighter ? 0.75 : 1);
      return m.round();
    }

    int reps(int n) => lighter ? max(1, (n * 0.75).round()) : n;
    Segment s(int sec, double v) => Segment(durationSec: sec, speed: v);

    /// Blocks of five minutes whose last one speeds up a little.
    List<Segment> waves(int min, double v) => [
      for (var left = min; left > 0; left -= 5) ...[
        s((left >= 5 ? 4 : left) * 60, v),
        if (left >= 5) s(60, v + 0.5),
      ],
    ];
    List<Segment> alternate(int step, {int extra = 0}) {
      final (n, run, walk) = _steps[min(step, _steps.length - 1)];
      final count = n == 1 ? 1 : reps(n) + extra;
      return [
        for (var i = 0; i < count; i++) ...[
          s(run, _run),
          if (walk > 0 && i < count - 1) s(walk, _brisk),
        ],
      ];
    }

    final core = switch (k) {
      CoachKind.walk => waves(minutes(15 + 5 * level, 30 + 5 * level), _brisk),
      CoachKind.recovery => [s(minutes(15, 20) * 60, _stroll + 0.5)],
      CoachKind.alternate => alternate(
        2 * level + (goal == CoachGoal.fiveK ? w : w ~/ 2),
      ),
      CoachKind.easy =>
        level == 0
            ? alternate(w ~/ 2)
            : [s(minutes(12 + 5 * level, 25 + 5 * level) * 60, _run)],
      CoachKind.intervals => [
        for (var i = 0, n = reps(6 + (4 * progress).round()); i < n; i++) ...[
          // Losing weight starts with fast walking, not with sprints.
          s(
            const [30, 45, 60][level],
            goal == CoachGoal.weight && level == 0 ? 6.5 : _fast,
          ),
          if (i < n - 1) s(const [90, 75, 60][level], _brisk - 0.5),
        ],
      ],
      CoachKind.long => switch (goal) {
        CoachGoal.weight => waves(
          minutes(25 + 5 * level, 45 + 5 * level),
          _brisk,
        ),
        CoachGoal.breath when level > 0 => [
          s(minutes(15 + 5 * level, 35 + 5 * level) * 60, _run),
        ],
        CoachGoal.breath => alternate(w ~/ 2, extra: 2),
        CoachGoal.fiveK => alternate(2 * level + w, extra: 1),
      },
      CoachKind.fiveK => _fiveK(),
    };
    return [
      s(k == CoachKind.recovery ? 180 : 300, _stroll),
      ...core,
      s(k == CoachKind.recovery ? 120 : 240, _stroll - 0.5),
    ];
  }

  /// Five kilometres, warm-up included. Beginners get a minute to walk now and then.
  List<Segment> _fiveK() {
    var km = _stroll * 300 / 3600;
    final out = <Segment>[];
    while (km < 5) {
      final need = ((5 - km) / _run * 60).ceil() * 60;
      final run = level == 0 && need > 12 * 60 ? 10 * 60 : need;
      out.add(Segment(durationSec: run, speed: _run));
      km += _run * run / 3600;
      if (km < 5) {
        out.add(Segment(durationSec: 60, speed: _brisk));
        km += _brisk / 60;
      }
    }
    return out;
  }
}

/// What the history says about the plan.
class CoachProgress {
  final Set<String> done;

  /// The session to do now; null once the plan is finished.
  final CoachSession? next;

  /// Something has already been done today: the next session can wait.
  final bool trainedToday;

  /// Back after ten days or more: the session has been made gentler.
  final bool comeback;
  const CoachProgress(this.done, this.next, this.trainedToday, this.comeback);

  static const _comebackDays = 10;

  factory CoachProgress.of(
    CoachPlan plan,
    Iterable<WorkoutSession> history, {
    DateTime? since,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final length = {for (final s in plan.all) s.id: s.program.totalSec};
    final done = <String>{
      for (final s in history)
        if (length[s.programId] case final int sec)
          // Stopping a little early still counts, giving up at the start does not.
          if (s.durationSec >= sec * 0.7 &&
              (since == null || !s.start.isBefore(since)))
            s.programId!,
    };
    // Having started a week, what was left of the previous ones is let go.
    final reached = plan.all
        .where((s) => done.contains(s.id))
        .fold(0, (a, s) => max(a, s.week));
    var next = plan.all
        .where((s) => s.week >= reached && !done.contains(s.id))
        .firstOrNull;

    bool sameDay(DateTime d) =>
        d.year == today.year && d.month == today.month && d.day == today.day;
    final real = history.where((s) => s.durationSec >= 600);
    final last = real.isEmpty
        ? null
        : real.map((s) => s.start).reduce((a, b) => a.isAfter(b) ? a : b);
    final comeback =
        next != null &&
        done.isNotEmpty &&
        last != null &&
        today.difference(last).inDays >= _comebackDays;
    if (comeback) {
      next = CoachPlan(
        plan.goal,
        days: plan.days,
        level: plan.level,
        pace: plan.pace - 0.5,
      ).sessions[next.week][next.index];
    }
    return CoachProgress(
      done,
      next,
      real.any((s) => sameDay(s.start)),
      comeback,
    );
  }
}
