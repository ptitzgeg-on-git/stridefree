import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/devices.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/state.dart';

/// Fake treadmill recording every command, in order.
class Fake extends Treadmill {
  final log = <String>[];
  @override
  String get name => 'Test';
  @override
  bool get controllable => true;
  @override
  Stream<TreadmillData> get data => const Stream.empty();
  @override
  Stream<bool> get connection => const Stream.empty();
  @override
  Future<void> start() async => log.add('start');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> setSpeed(double kmh) async => log.add('$kmh');
  @override
  Future<void> setIncline(double pct) async {}
  @override
  Future<void> disconnect() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeviceManager dev;
  late WorkoutController wc;
  late HistoryStore history;
  late Fake t;
  late DateTime now;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    SharedPreferences.setMockInitialValues({'countdown': false});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 5, 10);
    dev = DeviceManager();
    t = Fake()..supportsIncline = false;
    dev.treadmill = t;
    history = HistoryStore();
    wc = WorkoutController(dev, SettingsStore(), history)..clock = () => now;
  });
  tearDown(() => wc.dispose());

  void at(double kmh, [int seconds = 1]) {
    dev.last = TreadmillData(speedKmh: kmh);
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      wc.debugTick();
    }
  }

  /// Behaves like a real belt: follows the last speed asked, 0.5 km/h a second.
  void follow(int seconds) {
    for (var i = 0; i < seconds && wc.state == RunState.running; i++) {
      final v = dev.last.speedKmh ?? 0;
      final d = wc.targetSpeed - v;
      at(d.abs() <= 0.5 ? wc.targetSpeed : v + 0.5 * d.sign);
    }
  }

  Future<void> run(double kmh, {WorkoutProgram? program, Goal? goal}) async {
    await wc.begin(program: program, goal: goal ?? Goal.none);
    await pumpEventQueue();
    expect(wc.state, RunState.running);
    if (program == null) await wc.setSpeed(kmh);
    follow(30);
    expect(dev.last.speedKmh, kmh);
    t.log.clear();
  }

  test('slowing down on the console while speeding up is obeyed', () async {
    await run(3);
    wc.debugArmKick(now);
    await wc.setSpeed(8);
    t.log.clear();
    at(4);
    at(5);
    at(4.4);
    expect(wc.targetSpeed, 4.4);
    at(3.5);
    at(3, 30);
    expect(t.log, isEmpty, reason: 'nothing may push the belt back up');
    expect(wc.targetSpeed, 3);
  });

  test('an empty belt counts nothing once the real counters are known', () async {
    void counted(int steps, int meters, int seconds) {
      for (var i = 0; i <= seconds; i++) {
        now = now.add(const Duration(seconds: 1));
        wc.debugData(
          TreadmillData(
            speedKmh: 5,
            steps: steps * i,
            totalDistanceM: meters * i,
          ),
        );
        wc.debugTick();
      }
    }

    await run(5);
    expect(wc.stepsEstimated, true, reason: 'nothing proven yet');
    counted(2, 1, 20);
    expect(wc.stepsEstimated, false);
    wc.finish();

    await run(5);
    final kcal = wc.kcal;
    counted(0, 0, 60);
    expect(wc.steps, 0);
    expect(wc.distanceM, 0);
    expect(wc.kcal, kcal);
    counted(2, 1, 20);
    expect(wc.steps, greaterThan(30));
    expect(wc.kcal, greaterThan(kcal));
  });

  test('a speed changed on the console becomes the new reference', () async {
    await run(8);
    at(4, 12);
    expect(wc.targetSpeed, 4);
    expect(t.log, isEmpty);
    wc.nudgeSpeed(1);
    expect(t.log, ['4.5']);
  });

  test('belt stopped on the console pauses without any command', () async {
    await run(5);
    at(0, 3);
    expect(wc.state, RunState.running, reason: 'not on a brief zero');
    at(0, 2);
    expect(wc.state, RunState.paused);
    expect(wc.pausedByBelt, isTrue);
    final frozen = wc.elapsed;
    at(0, 20);
    expect(wc.elapsed, frozen);
    at(2, 4);
    expect(wc.state, RunState.running);
    expect(wc.targetSpeed, 2);
    expect(t.log, isEmpty);
  });

  test('resume restarts at 3 km/h then climbs 1 km/h at a time', () async {
    await run(6);
    await wc.togglePause();
    at(0, 5);
    expect(wc.pausedByBelt, isFalse);
    t.log.clear();
    await wc.togglePause();
    expect(t.log, ['start', '3.0']);
    follow(40);
    final speeds = t.log.skip(1).map(double.parse).toList();
    for (var i = 1; i < speeds.length; i++) {
      expect(speeds[i] - speeds[i - 1], lessThanOrEqualTo(1));
    }
    expect(speeds.last, 6);
    expect(wc.rampGoal, isNull);
  });

  test('the ramp waits for the belt and yields to the user', () async {
    await run(6);
    await wc.togglePause();
    at(0, 2);
    await wc.togglePause();
    at(0, 10);
    expect(wc.targetSpeed, 3, reason: 'belt not moving: no climb');
    await wc.setSpeed(2);
    follow(30);
    expect(wc.targetSpeed, 2);
  });

  test('a speed chosen while paused is not sent to the belt', () async {
    await run(5);
    await wc.togglePause();
    t.log.clear();
    await wc.setSpeed(7);
    expect(t.log, isEmpty);
    expect(wc.targetSpeed, 7);
  });

  test('goal reached: slows down step by step, then stops', () async {
    await run(7, goal: const Goal(GoalType.time, 1));
    while (!wc.coolingDown) {
      at(7);
    }
    expect(t.log, ['6.0']);
    await wc.setSpeed(12);
    expect(t.log, ['6.0'], reason: 'never faster while ending');
    follow(40);
    expect(wc.state, RunState.idle);
    expect(t.log.last, 'stop');
    final speeds = t.log.take(t.log.length - 1).map(double.parse).toList();
    for (var i = 1; i < speeds.length; i++) {
      expect(speeds[i - 1] - speeds[i], inInclusiveRange(0, 1));
    }
    expect(history.sessions, hasLength(1));
  });

  test('the belt is stopped even if it ignores the slow-down', () async {
    await run(7, goal: const Goal(GoalType.time, 1));
    at(7, 120);
    expect(wc.state, RunState.idle);
    expect(t.log.last, 'stop');
  });

  test('Finish stops at once', () async {
    await run(7);
    wc.finish();
    expect(t.log, ['stop']);
  });

  test('slowing down also applies to the next segments', () async {
    final p = WorkoutProgram(
      id: 'x',
      name: 'x',
      segments: [
        Segment(durationSec: 60, speed: 5),
        Segment(durationSec: 60, speed: 8),
      ],
    );
    await run(5, program: p);
    await wc.setSpeed(4);
    follow(5);
    t.log.clear();
    follow(40);
    expect(wc.segmentIndex, 1);
    expect(t.log.first, '6.4', reason: '8 x 4/5');
  });

  test('profiles keep their own data; the first keeps the old data', () async {
    SharedPreferences.setMockInitialValues({'weight': 80.0});
    prefs = await SharedPreferences.getInstance();
    final s = SettingsStore(), h = HistoryStore();
    final profiles = ProfileStore(s, h);
    expect(s.weightKg, 80);
    profiles.add('B');
    expect(s.weightKg, 75);
    s.update(weight: 60);
    h.add(
      WorkoutSession(
        id: '1',
        start: now,
        title: 't',
        durationSec: 60,
        distanceKm: 1,
        kcal: 10,
        maxSpeed: 5,
      ),
    );
    final b = profiles.current;
    profiles.select(profiles.all.first);
    expect(s.weightKg, 80);
    expect(h.sessions, isEmpty);
    profiles.select(b);
    expect(s.weightKg, 60);
    expect(h.sessions, hasLength(1));
    expect(ProfileStore(s, h).current.name, 'B', reason: 'kept on restart');
    await profiles.remove(b);
    expect(s.weightKg, 80);
    expect(prefs.getKeys().where((k) => k.startsWith('${b.id}/')), isEmpty);
  });

  test('Mobvoi packet: speed, distance, time and real steps', () {
    final d = parseTreadmillData([
      0x84, 0x24, // flags: distance, energy, elapsed, steps
      0xF4, 0x01, // 5.00 km/h
      0x10, 0x27, 0x00, // 10000 m
      0x64, 0x00, 0x00, 0x00, 0x00, // energy
      0x3C, 0x00, // 60 s
      0x39, 0x30, 0x00, // 12345 steps
    ]);
    expect(d.speedKmh, 5);
    expect(d.totalDistanceM, 10000);
    expect(d.elapsedS, 60);
    expect(d.steps, 12345);
  });
}
