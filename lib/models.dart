// Data models: device data, program segments, workout records.

import 'package:intl/intl.dart';

import 'l10n.dart';

class TreadmillData {
  final double? speedKmh;
  final double? inclinePct;
  final int? totalDistanceM;
  final int? kcal;
  final int? heartRate;
  final int? elapsedS;

  /// Total steps counted by the treadmill (only some treadmills, e.g. FitShow)
  final int? steps;

  const TreadmillData({
    this.speedKmh,
    this.inclinePct,
    this.totalDistanceM,
    this.kcal,
    this.heartRate,
    this.elapsedS,
    this.steps,
  });

  /// Fills fields missing from [next] using this packet.
  /// FTMS treadmills may split data across packets using the "More Data" flag
  /// (e.g. one with speed, another with distance); using only the last packet loses speed.
  TreadmillData merge(TreadmillData next) => TreadmillData(
    speedKmh: next.speedKmh ?? speedKmh,
    inclinePct: next.inclinePct ?? inclinePct,
    totalDistanceM: next.totalDistanceM ?? totalDistanceM,
    kcal: next.kcal ?? kcal,
    heartRate: next.heartRate ?? heartRate,
    elapsedS: next.elapsedS ?? elapsedS,
    steps: next.steps ?? steps,
  );
}

class Segment {
  int durationSec;
  double speed; // km/h
  double incline; // %

  Segment({required this.durationSec, required this.speed, this.incline = 0});

  Segment copy() =>
      Segment(durationSec: durationSec, speed: speed, incline: incline);

  Map<String, dynamic> toJson() => {'d': durationSec, 's': speed, 'i': incline};

  factory Segment.fromJson(Map<String, dynamic> j) => Segment(
    durationSec: (j['d'] as num).toInt(),
    speed: (j['s'] as num).toDouble(),
    incline: (j['i'] as num?)?.toDouble() ?? 0,
  );
}

class WorkoutProgram {
  final String id;
  String name;
  String description;
  List<Segment> segments;
  final bool builtIn;

  /// Kind of session, announced by the coach's voice (a CoachKind name).
  final String? theme;

  WorkoutProgram({
    required this.id,
    required this.name,
    this.description = '',
    required this.segments,
    this.builtIn = false,
    this.theme,
  });

  int get totalSec => segments.fold(0, (a, s) => a + s.durationSec);
  double get maxSpeed =>
      segments.fold(0.0, (a, s) => s.speed > a ? s.speed : a);
  double get estimatedKm =>
      segments.fold(0.0, (a, s) => a + s.speed * s.durationSec / 3600);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'desc': description,
    'segments': segments.map((s) => s.toJson()).toList(),
    if (theme != null) 'theme': theme,
  };

  factory WorkoutProgram.fromJson(Map<String, dynamic> j) => WorkoutProgram(
    id: j['id'] as String,
    name: j['name'] as String,
    description: (j['desc'] as String?) ?? '',
    segments: (j['segments'] as List)
        .map((e) => Segment.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    theme: j['theme'] as String?,
  );
}

enum GoalType { none, time, distance, calories }

class Goal {
  final GoalType type;
  final double value; // minutes / km / kcal

  const Goal(this.type, this.value);
  static const none = Goal(GoalType.none, 0);

  String get label => switch (type) {
    GoalType.none => l10n.free,
    GoalType.time => '${value.toStringAsFixed(0)} ${l10n.minutesUnit}',
    GoalType.distance => '${value.toStringAsFixed(1)} km',
    GoalType.calories => '${value.toStringAsFixed(0)} kcal',
  };
}

class WorkoutSession {
  final String id;
  final DateTime start;
  final String title;
  final int durationSec;
  final double distanceKm;
  final double kcal;
  final double maxSpeed;
  final int? avgHr;
  final int? maxHr;
  final double elevationM;

  /// Step count; null = unknown (old / imported records)
  final int? steps;

  /// true: steps were estimated from distance and height, not from the treadmill
  final bool stepsEstimated;
  final List<double> speedSamples; // every 5 s
  final List<int> hrSamples; // every 5 s (0 = no data)
  final String?
  source; // source if imported: 'Strava', 'Apple Health', 'TCX'...

  /// The program, once enough of it was done to count as completed.
  final String? programId;

  WorkoutSession({
    required this.id,
    required this.start,
    required this.title,
    required this.durationSec,
    required this.distanceKm,
    required this.kcal,
    required this.maxSpeed,
    this.avgHr,
    this.maxHr,
    this.elevationM = 0,
    this.steps,
    this.stepsEstimated = false,
    this.speedSamples = const [],
    this.hrSamples = const [],
    this.source,
    this.programId,
  });

  double get avgSpeed =>
      durationSec == 0 ? 0 : distanceKm / (durationSec / 3600);

  /// Average pace (min/km)
  double? get paceMinPerKm =>
      distanceKm < 0.01 ? null : (durationSec / 60) / distanceKm;

  Map<String, dynamic> toJson() => {
    'id': id,
    'start': start.toIso8601String(),
    'title': title,
    'dur': durationSec,
    'km': distanceKm,
    'kcal': kcal,
    'max': maxSpeed,
    'ahr': avgHr,
    'mhr': maxHr,
    'elev': elevationM,
    if (steps != null) 'steps': steps,
    if (stepsEstimated) 'stEst': true,
    'ss': speedSamples,
    'hs': hrSamples,
    if (source != null) 'src': source,
    if (programId != null) 'pid': programId,
  };

  factory WorkoutSession.fromJson(Map<String, dynamic> j) => WorkoutSession(
    id: j['id'] as String,
    start: DateTime.parse(j['start'] as String),
    title: j['title'] as String,
    durationSec: (j['dur'] as num).toInt(),
    distanceKm: (j['km'] as num).toDouble(),
    kcal: (j['kcal'] as num).toDouble(),
    maxSpeed: (j['max'] as num).toDouble(),
    avgHr: (j['ahr'] as num?)?.toInt(),
    maxHr: (j['mhr'] as num?)?.toInt(),
    elevationM: (j['elev'] as num?)?.toDouble() ?? 0,
    steps: (j['steps'] as num?)?.toInt(),
    stepsEstimated: j['stEst'] == true,
    speedSamples: ((j['ss'] as List?) ?? [])
        .map((e) => (e as num).toDouble())
        .toList(),
    hrSamples: ((j['hs'] as List?) ?? [])
        .map((e) => (e as num).toInt())
        .toList(),
    source: j['src'] as String?,
    programId: j['pid'] as String?,
  );
}

// ---------- Step estimation ----------

/// Length of a single step (m): approximation from height and speed.
/// ~41% of height when walking; when running, stride lengthens with speed (~60–80%).
double strideLengthM(double heightCm, double kmh) {
  final h = heightCm / 100;
  if (kmh < 7) return h * 0.415;
  return h * (0.6 + ((kmh - 7) * 0.025).clamp(0.0, 0.2));
}

/// Formats the step count compactly (e.g. 4.512 / 4,512). Prefixed with ≈ if estimated.
String fmtSteps(int steps, {bool estimated = false}) {
  final s = NumberFormat.decimalPattern(l10n.localeName).format(steps);
  return estimated ? '≈$s' : s;
}

// ---------- Formatting helpers ----------

String fmtDuration(int sec) {
  final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String fmtPace(double? minPerKm) {
  if (minPerKm == null ||
      minPerKm.isInfinite ||
      minPerKm.isNaN ||
      minPerKm > 60) {
    return '--:--';
  }
  final total = (minPerKm * 60).round();
  return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
}

// ---------- Built-in programs (all free) ----------

List<Segment> _intervals(
  int reps,
  int fastSec,
  double fast,
  int slowSec,
  double slow, {
  double incline = 0,
}) {
  return [
    for (var i = 0; i < reps; i++) ...[
      Segment(durationSec: fastSec, speed: fast, incline: incline),
      Segment(durationSec: slowSec, speed: slow, incline: incline),
    ],
  ];
}

/// Getter: names and descriptions follow language changes.
List<WorkoutProgram> get builtInPrograms => [
  WorkoutProgram(
    id: 'b_walk',
    theme: 'walk',
    name: l10n.briskWalk,
    description: l10n.briskWalkDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 300, speed: 4.0),
      Segment(durationSec: 600, speed: 5.5, incline: 2),
      Segment(durationSec: 600, speed: 6.0, incline: 3),
      Segment(durationSec: 300, speed: 5.5, incline: 1),
      Segment(durationSec: 300, speed: 4.0),
    ],
  ),
  WorkoutProgram(
    id: 'b_hiit',
    theme: 'intervals',
    name: 'HIIT 20',
    description: l10n.hiitDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 180, speed: 5.0),
      ..._intervals(8, 30, 12.0, 90, 5.5),
      Segment(durationSec: 120, speed: 4.5),
    ],
  ),
  WorkoutProgram(
    id: 'b_hill',
    theme: 'walk',
    name: l10n.hillClimb,
    description: l10n.hillClimbDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 180, speed: 5.0),
      Segment(durationSec: 180, speed: 5.5, incline: 3),
      Segment(durationSec: 180, speed: 5.5, incline: 5),
      Segment(durationSec: 180, speed: 5.5, incline: 7),
      Segment(durationSec: 180, speed: 5.0, incline: 9),
      Segment(durationSec: 180, speed: 5.0, incline: 11),
      Segment(durationSec: 180, speed: 5.5, incline: 6),
      Segment(durationSec: 240, speed: 4.5),
    ],
  ),
  WorkoutProgram(
    id: 'b_12330',
    theme: 'walk',
    name: l10n.incline30,
    description: l10n.incline30Description,
    builtIn: true,
    segments: [
      Segment(durationSec: 120, speed: 4.0, incline: 4),
      Segment(durationSec: 1800, speed: 4.8, incline: 12),
      Segment(durationSec: 120, speed: 4.0, incline: 2),
    ],
  ),
  WorkoutProgram(
    id: 'b_c25k',
    theme: 'alternate',
    name: l10n.program5kPrepWeek1,
    description: l10n.program5kDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 300, speed: 5.0),
      ..._intervals(8, 60, 8.0, 90, 5.5),
      Segment(durationSec: 300, speed: 4.5),
    ],
  ),
  WorkoutProgram(
    id: 'b_pyramid',
    theme: 'intervals',
    name: l10n.pyramidRun,
    description: l10n.pyramidDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 180, speed: 5.0),
      for (final s in [7.0, 8.0, 9.0, 10.0, 11.0, 10.0, 9.0, 8.0, 7.0])
        Segment(durationSec: 120, speed: s),
      Segment(durationSec: 180, speed: 5.0),
    ],
  ),
  WorkoutProgram(
    id: 'b_fatburn',
    theme: 'walk',
    name: l10n.fatBurnZone,
    description: l10n.fatBurnZoneDescription,
    builtIn: true,
    segments: [
      Segment(durationSec: 300, speed: 5.0),
      Segment(durationSec: 600, speed: 6.5, incline: 2),
      Segment(durationSec: 600, speed: 7.0, incline: 3),
      Segment(durationSec: 600, speed: 6.5, incline: 4),
      Segment(durationSec: 300, speed: 5.0),
    ],
  ),
];
