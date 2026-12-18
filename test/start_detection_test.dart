import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/devices.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/state.dart';

/// Fake treadmill whose real start is controlled by the test.
class GatedTreadmill extends Treadmill {
  GatedTreadmill({this.detectStart = true});

  final bool detectStart;
  final speeds = <double>[];
  final started = Completer<void>();
  final feed = StreamController<TreadmillData>.broadcast();
  bool startCalled = false;

  @override
  String get name => 'Gated';
  @override
  bool get supportsStartDetection => detectStart;
  @override
  Stream<TreadmillData> get data => feed.stream;
  @override
  Stream<bool> get connection => const Stream.empty();

  @override
  Future<void> waitForStart() =>
      detectStart ? started.future : Future<void>.value();

  @override
  Future<void> start() async {
    startCalled = true;
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> setSpeed(double kmh) async => speeds.add(kmh);
  @override
  Future<void> setIncline(double pct) async {}
  @override
  Future<void> disconnect() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeviceManager dev;
  late WorkoutController wc;

  Future<void> setUpController(Treadmill t) async {
    SharedPreferences.setMockInitialValues({'countdown': false});
    prefs = await SharedPreferences.getInstance();
    dev = DeviceManager();
    dev.treadmill = t;
    wc = WorkoutController(dev, SettingsStore(), HistoryStore());
    addTearDown(() => wc.finish());
  }

  test(
    'waits for the belt to start before starting the clock and sending the target',
    () async {
      final t = GatedTreadmill();
      await setUpController(t);

      await wc.begin();
      expect(wc.state, RunState.starting);
      expect(t.startCalled, isTrue);
      expect(t.speeds, isEmpty);
      expect(wc.elapsed, 0);

      t.started.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(wc.state, RunState.running);
      expect(t.speeds, [3.0]);
      expect(wc.elapsed, 0);
    },
  );

  test(
    'a treadmill whose counters stay at 0 does not stay stuck on starting',
    () async {
      final t = GatedTreadmill();
      await setUpController(t);
      wc.startTimeout = const Duration(milliseconds: 50);

      await wc.begin();
      expect(wc.state, RunState.starting);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(wc.state, RunState.running);
      expect(t.speeds, [3.0]);
      await wc.setSpeed(4.5);
      expect(t.speeds.last, 4.5);
    },
  );

  test('cancelling while starting does not start the workout later', () async {
    final t = GatedTreadmill();
    await setUpController(t);
    wc.startTimeout = const Duration(milliseconds: 50);

    await wc.begin();
    wc.finish();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(wc.state, RunState.idle);
    expect(t.speeds, isEmpty);
  });

  test('a cancelled start does not cut the next start short', () async {
    final t = GatedTreadmill();
    await setUpController(t);
    wc.startTimeout = const Duration(milliseconds: 200);

    await wc.begin();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    wc.finish();
    await wc.begin();
    await Future<void>.delayed(const Duration(milliseconds: 130));
    expect(wc.state, RunState.starting);

    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(wc.state, RunState.running);
    expect(t.speeds, [3.0]);
  });

  test(
    'treadmills without start detection keep the old immediate start',
    () async {
      final t = GatedTreadmill(detectStart: false);
      await setUpController(t);

      await wc.begin();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(wc.state, RunState.running);
      expect(t.speeds, [3.0]);
    },
  );

  test(
    'FTMS start signal uses elapsed/distance, never the reported target speed',
    () {
      expect(
        treadmillDataStarted(const TreadmillData(speedKmh: 3)),
        isFalse,
        reason: 'the target speed can be echoed during the countdown',
      );
      expect(treadmillDataStarted(const TreadmillData(elapsedS: 1)), isTrue);
      expect(
        treadmillDataStarted(const TreadmillData(totalDistanceM: 1)),
        isTrue,
      );
    },
  );
}
