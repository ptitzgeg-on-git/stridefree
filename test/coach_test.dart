import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/coach.dart';
import 'package:stride_free/coach_voice.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/state.dart';

import 'safety_test.dart' show Fake;

final monday = DateTime(2026, 12, 7, 18);

WorkoutSession done(CoachSession s, DateTime start, {double part = 1}) =>
    WorkoutSession(
      id: '${s.id}/$start',
      start: start,
      title: s.program.name,
      durationSec: (s.program.totalSec * part).round(),
      distanceKm: 3,
      kcal: 200,
      maxSpeed: 8,
      speedSamples: const [],
      hrSamples: const [],
      programId: s.id,
    );

extension on List<String> {
  bool isOnly(String family) => length == 1 && first.startsWith('${family}_');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final plans = [
    for (final g in CoachGoal.values)
      for (var days = 2; days <= 5; days++)
        for (var level = 0; level <= 2; level++)
          for (final pace in [-1.0, 0.0, 2.0])
            CoachPlan(g, days: days, level: level, pace: pace),
  ];

  test('every session can be done on a home treadmill', () {
    for (final p in plans) {
      final ids = p.all.map((s) => s.id).toSet();
      expect(ids.length, p.all.length);
      expect(p.all.length, p.weeks * p.days);
      for (final s in p.all) {
        final why = '${s.id} level ${p.level} pace ${p.pace}';
        final segments = s.program.segments;
        for (final x in segments) {
          expect(x.speed, inInclusiveRange(1, 12), reason: why);
          expect(x.speed * 2 % 1, 0, reason: why);
          expect(x.durationSec, greaterThanOrEqualTo(30), reason: why);
        }
        expect(s.program.totalSec / 60, inInclusiveRange(18, 75), reason: why);
        // Starts and ends quietly.
        expect(segments.first.speed, lessThanOrEqualTo(5), reason: why);
        expect(segments.last.speed, lessThanOrEqualTo(4.5), reason: why);
      }
    }
  });

  test('beginners start gently and the plan gets harder', () {
    for (final g in CoachGoal.values) {
      final p = CoachPlan(g);
      double load(List<CoachSession> w) => w.fold(
        0,
        (a, s) =>
            a +
            s.program.segments.fold(0, (b, x) => b + x.durationSec * x.speed),
      );
      expect(load(p.sessions.last), greaterThan(load(p.sessions.first)));
      // The fourth week is a lighter one.
      expect(load(p.sessions[3]), lessThan(load(p.sessions[2])));
      final longest = p.sessions.first
          .expand((s) => s.program.segments)
          .where((x) => x.speed >= runningSpeed)
          .fold(0, (a, x) => a > x.durationSec ? a : x.durationSec);
      expect(longest, lessThanOrEqualTo(60));
    }
  });

  test('the plan to 5 km ends with five kilometres', () {
    for (var level = 0; level <= 2; level++) {
      final s = CoachPlan(CoachGoal.fiveK, level: level).sessions.last.last;
      expect(s.kind, CoachKind.fiveK);
      final km = s.program.segments.fold(
        0.0,
        (a, x) => a + x.speed * x.durationSec / 3600,
      );
      expect(km, inInclusiveRange(5, 6));
    }
  });

  group('progress', () {
    final plan = CoachPlan(CoachGoal.weight);
    CoachProgress at(DateTime now, List<WorkoutSession> h, {DateTime? since}) =>
        CoachProgress.of(plan, h, now: now, since: since);

    test('goes from one session to the next', () {
      expect(at(monday, const []).next, plan.sessions[0][0]);
      final one = done(plan.sessions[0][0], monday);
      final p = at(monday.add(const Duration(hours: 2)), [one]);
      expect(p.next, plan.sessions[0][1]);
      expect(p.trainedToday, isTrue);
      expect(
        at(monday.add(const Duration(days: 1)), [one]).trainedToday,
        isFalse,
      );
    });

    test('giving up at the start does not count, stopping early does', () {
      final s = plan.sessions[0][0];
      expect(at(monday, [done(s, monday, part: .4)]).next, s);
      expect(at(monday, [done(s, monday, part: .8)]).next, isNot(s));
    });

    test('starting again forgets what was done before', () {
      final h = [done(plan.sessions[0][0], monday)];
      final since = monday.add(const Duration(days: 1));
      expect(at(since, h, since: since).next, plan.sessions[0][0]);
    });

    test('a later week lets the previous one go', () {
      final h = [done(plan.sessions[2][0], monday)];
      expect(at(monday, h).next, plan.sessions[2][1]);
    });

    test('ten days off: the next session is gentler', () {
      final h = [done(plan.sessions[0][0], monday)];
      final p = at(monday.add(const Duration(days: 12)), h);
      expect(p.comeback, isTrue);
      expect(p.next!.id, plan.sessions[0][1].id);
      expect(
        p.next!.program.maxSpeed,
        lessThanOrEqualTo(plan.sessions[0][1].program.maxSpeed),
      );
    });

    test('a finished plan has no next session', () {
      final h = [for (final s in plan.all) done(s, monday)];
      expect(at(monday, h).next, isNull);
    });
  });

  group('voice', () {
    /// (second, ids, cuts what was being said)
    late List<(double, List<String>, bool)> said;
    late DateTime now, until;
    late SettingsStore settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'lang': 'fr',
        'countdown': false,
        'speedLimit': 12.0,
      });
      prefs = await SharedPreferences.getInstance();
      settings = SettingsStore()..applyLanguage();
      await CoachVoice.load();
      said = [];
      now = monday;
      until = monday;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
        return null;
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('stride_free/cue'),
        (c) async {
          if (c.method != 'say') return null;
          final ids = (c.arguments['ids'] as List).cast<String>();
          said.add((
            now.difference(monday).inMilliseconds / 1000,
            ids,
            now.isBefore(until) && c.arguments['now'] as bool,
          ));
          until = (now.isBefore(until) ? until : now).add(
            Duration(
              milliseconds: ids.fold(
                0,
                (a, id) => a + CoachVoice.phrases[id]!.ms + 150,
              ),
            ),
          );
          return null;
        },
      );
    });
    tearDown(() => CoachVoice.phrases = const {});

    Future<void> walk(WorkoutProgram p) async {
      final dev = DeviceManager();
      dev.treadmill = Fake()
        ..supportsIncline = false
        ..maxSpeed = 12;
      final wc = WorkoutController(dev, settings, HistoryStore())
        ..clock = () => now;
      await wc.begin(program: p);
      await pumpEventQueue();
      for (var i = 0; i < p.totalSec + 5; i++) {
        if (wc.state != RunState.running) break;
        now = now.add(const Duration(seconds: 1));
        dev.last = TreadmillData(speedKmh: wc.targetSpeed);
        wc.debugTick();
        await Future<void>.value();
      }
      await pumpEventQueue();
      wc.dispose();
    }

    test('has its recordings', () {
      expect(CoachVoice.phrases.length, greaterThan(70));
    });

    for (final g in CoachGoal.values) {
      test('talks, but never over itself: ${g.name}', () async {
        for (final s in CoachPlan(g, level: 1, days: 5).all) {
          if (s.week.isOdd) continue;
          said.clear();
          now = until = monday;
          await walk(s.program);
          final why = '${s.id} ${s.kind.name}: $said';
          expect(said, isNotEmpty, reason: why);
          // Cut by the next one: none.
          expect(said.where((x) => x.$3), isEmpty, reason: why);
          // One push per effort, not three in a row.
          final chat = said.where((x) => x.$2.isOnly('effort')).toList();
          for (var i = 1; i < chat.length; i++) {
            expect(chat[i].$1 - chat[i - 1].$1, greaterThan(30), reason: why);
          }
          // Silence more often than not.
          final talk = said
              .expand((x) => x.$2)
              .fold(0, (a, id) => a + CoachVoice.phrases[id]!.ms);
          expect(talk / 1000 / s.program.totalSec, lessThan(.4), reason: why);
          // And never a long time alone.
          for (var i = 1; i < said.length; i++) {
            expect(said[i].$1 - said[i - 1].$1, lessThan(150), reason: why);
          }
        }
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('switched off, it is silent', () async {
      settings.setCoachVoice(false);
      await walk(CoachPlan(CoachGoal.weight).sessions[0][0].program);
      expect(said, isEmpty);
    });
  });
}
