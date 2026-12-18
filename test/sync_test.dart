import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/health.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/state.dart';
import 'package:stride_free/sync.dart';

class MemoryRemote implements SyncRemote {
  final files = <String, String>{};
  bool down = false;
  int writes = 0;

  void _check() {
    if (down) throw Exception('down');
  }

  @override
  Future<List<String>> list() async {
    _check();
    return ['', ...files.keys];
  }

  @override
  Future<String?> read(String name) async {
    _check();
    return files[name];
  }

  @override
  Future<void> write(String name, String body) async {
    _check();
    writes++;
    files[name] = body;
  }
}

/// One phone: its own storage, sharing the remote with the others.
class Phone {
  final MemoryRemote remote;
  Map<String, Object> _saved = {};
  late SettingsStore settings;
  late HistoryStore history;
  late ProfileStore profiles;
  late ProgramStore programs;
  late SyncStore sync;
  bool busy = false;
  Phone(this.remote);

  Future<void> use(Future<void> Function() body) async {
    SharedPreferences.setMockInitialValues(_saved);
    prefs = await SharedPreferences.getInstance();
    settings = SettingsStore();
    history = HistoryStore();
    profiles = ProfileStore(settings, history);
    programs = ProgramStore();
    sync = SyncStore(remote, profiles, settings, history, programs, () => busy);
    await body();
    sync.dispose();
    _saved = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
  }
}

WorkoutSession session(String id, int day, {String? source}) => WorkoutSession(
  id: id,
  start: DateTime(2026, 12, day, 18),
  title: 'Walk',
  durationSec: 600,
  distanceKm: 0.8,
  kcal: 40,
  maxSpeed: 5,
  steps: 1100,
  speedSamples: const [5, 5.5],
  hrSamples: const [0, 0],
  source: source,
);

WorkoutProgram program(String id, String name) =>
    WorkoutProgram.fromJson({...builtInPrograms.first.toJson(), 'id': id})
      ..toJson();

class FakeWriter extends HealthWriter {
  final sent = <String>[];
  bool allow = true, works = true;
  @override
  Future<bool> authorize() async => allow;
  @override
  Future<bool> write(WorkoutSession s) async {
    if (works) sent.add(s.id);
    return works;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryRemote remote;
  late Phone a, b;

  setUp(() {
    remote = MemoryRemote();
    a = Phone(remote);
    b = Phone(remote);
  });

  Future<void> seedA() => a.use(() async {
    a.profiles.rename(a.profiles.current, 'Ana');
    a.settings.update(weight: 61, height: 168);
    a.history.add(session('1', 10));
    await a.sync.sync();
    expect(a.sync.failed, false);
  });

  test(
    'a blank phone sends nothing and is offered the other profile',
    () async {
      await seedA();
      await b.use(() async {
        await b.sync.sync();
        expect(remote.files.length, 1);
        expect(b.sync.elsewhere.single.name, 'Ana');
        await b.sync.adopt(b.sync.elsewhere.single);
        expect(b.profiles.all.length, 1, reason: 'the blank profile is reused');
        expect(b.profiles.current.name, 'Ana');
        expect(b.settings.weightKg, 61);
        expect(b.history.sessions.single.steps, 1100);
        expect(b.sync.elsewhere, isEmpty);
      });
    },
  );

  test('two people stay apart, each adds the other without mixing', () async {
    await seedA();
    await b.use(() async {
      b.profiles.rename(b.profiles.current, 'Bob');
      b.history.add(session('9', 12));
      await b.sync.sync();
      expect(b.history.sessions.single.id, '9');
      await b.sync.adopt(b.sync.elsewhere.single);
      expect(b.profiles.all.length, 2);
      expect(b.history.sessions.single.id, '1');
      b.profiles.select(b.profiles.all.first);
      expect(b.history.sessions.single.id, '9');
    });
    expect(remote.files.length, 2);
  });

  test('workouts from both phones add up, deletions stick', () async {
    await seedA();
    await b.use(() async {
      await b.sync.sync();
      await b.sync.adopt(b.sync.elsewhere.single);
      b.history.add(session('2', 11));
      b.history.remove('1');
      await b.sync.sync();
    });
    await a.use(() async {
      a.history.add(session('3', 12));
      await a.sync.sync();
      expect(a.history.sessions.map((s) => s.id), ['3', '2']);
      final before = remote.writes;
      await a.sync.sync();
      expect(remote.writes, before, reason: 'nothing new, nothing written');
    });
    await b.use(() async {
      await b.sync.sync();
      expect(b.history.sessions.map((s) => s.id), ['3', '2']);
    });
  });

  test('the latest change of weight wins', () async {
    await seedA();
    await b.use(() async {
      await b.sync.sync();
      await b.sync.adopt(b.sync.elsewhere.single);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      b.settings.update(weight: 59);
      await b.sync.sync();
    });
    await a.use(() async {
      expect(a.settings.weightKg, 61);
      await a.sync.sync();
      expect(a.settings.weightKg, 59);
      expect(a.settings.heightCm, 168);
    });
  });

  test('server down: nothing lost, sent the next time', () async {
    remote.down = true;
    await a.use(() async {
      a.profiles.rename(a.profiles.current, 'Ana');
      a.history.add(session('1', 10));
      await a.sync.sync();
      expect(a.sync.failed, true);
      expect(a.history.sessions.length, 1);
      remote.down = false;
      await a.sync.sync();
      expect(a.sync.failed, false);
      expect(remote.files.values.single, contains('"id":"1"'));
    });
  });

  test('a damaged file is rebuilt from the phone', () async {
    await seedA();
    final name = remote.files.keys.single;
    remote.files[name] = remote.files[name]!.substring(0, 40);
    await a.use(() async {
      await a.sync.sync();
      expect(a.history.sessions.length, 1);
      expect((jsonDecode(remote.files[name]!)['sessions'] as List).length, 1);
    });
  });

  test('no sync during a workout', () async {
    await a.use(() async {
      a.history.add(session('1', 10));
      a.busy = true;
      await a.sync.sync();
      expect(remote.files, isEmpty);
    });
  });

  test('programs: shared, and a deletion reaches the other phone', () async {
    await a.use(() async {
      a.programs.upsert(program('x1', 'Mine'));
      await a.sync.sync();
    });
    await b.use(() async {
      await b.sync.sync();
      expect(b.programs.custom.single.id, 'x1');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      b.programs.remove('x1');
      await b.sync.sync();
    });
    await a.use(() async {
      await a.sync.sync();
      expect(a.programs.custom, isEmpty);
    });
  });

  test('Health: refused stays off; then each own workout goes once', () async {
    await a.use(() async {
      a.history
        ..add(session('1', 10))
        ..add(session('2', 11, source: 'Strava'));
      final w = FakeWriter()..allow = false;
      final h = HealthStore(a.profiles, a.history, writer: w);
      expect(await h.setEnabled(true), false);
      expect(h.enabled, false);
      w.allow = true;
      w.works = false;
      expect(await h.setEnabled(true), true);
      await pumpEventQueue();
      expect(w.sent, isEmpty);
      w.works = true;
      a.history.add(session('3', 12));
      await pumpEventQueue();
      expect(w.sent, unorderedEquals(['1', '3']));
      a.history.add(session('4', 13));
      await pumpEventQueue();
      expect(w.sent.length, 3);
      a.profiles.add('Bob');
      expect(h.enabled, false, reason: 'enabled per profile');
      h.dispose();
    });
  });

  test('favourite programs follow the person to the other phone', () async {
    late String syncId;
    await a.use(() async {
      a.settings.toggleFavorite('b_hiit');
      await a.sync.sync();
      syncId = prefs.getString(profileKey(a.profiles.current.id, 'syncId'))!;
    });
    await b.use(() async {
      await b.sync.sync();
      await b.sync.adopt(
        b.sync.elsewhere.firstWhere((r) => r.syncId == syncId),
      );
      expect(b.settings.favorites, ['b_hiit']);
    });
  });

  test("the coach's plan follows the person to the other phone", () async {
    late String syncId;
    late int since;
    await a.use(() async {
      a.settings.setCoach(goal: 'breath', days: 4, level: 1);
      a.settings.setCoach(pace: .5);
      since = a.settings.coachSince;
      await a.sync.sync();
      syncId = prefs.getString(profileKey(a.profiles.current.id, 'syncId'))!;
    });
    await b.use(() async {
      await b.sync.sync();
      await b.sync.adopt(
        b.sync.elsewhere.firstWhere((r) => r.syncId == syncId),
      );
      final s = b.settings;
      expect(s.coachGoal, 'breath');
      expect((s.coachDays, s.coachLevel, s.coachPace), (4, 1, .5));
      expect(s.coachSince, since);
    });
  });

  test('a goal in steps follows the person to the other phone', () async {
    await seedA();
    await a.use(() async {
      a.settings.update(goal: 'both', weeklySteps: 42000);
      await a.sync.sync();
    });
    await b.use(() async {
      await b.sync.sync();
      await b.sync.adopt(b.sync.elsewhere.single);
      final s = b.settings;
      expect((s.goalKind, s.weeklyGoalSteps), ('both', 42000));
      expect(s.weekDone(s.weeklyGoalKm, 41999), isFalse);
      expect(s.weekDone(s.weeklyGoalKm - 1, 42000), isFalse);
      expect(s.weekDone(s.weeklyGoalKm, 42000), isTrue);
      s.update(goal: 'steps');
      expect(s.weekDone(0, 42000), isTrue);
      s.update(goal: 'km');
      expect(s.weekDone(s.weeklyGoalKm, 0), isTrue);
    });
  });
}
