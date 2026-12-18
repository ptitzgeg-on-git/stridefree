import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stride_free/models.dart';
import 'package:stride_free/program_view.dart';
import 'package:stride_free/screens/workout.dart';
import 'package:stride_free/state.dart';

import 'safety_test.dart' show Fake;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('repeated steps are grouped', () {
    Segment s(double v) => Segment(durationSec: 30, speed: v);
    final g = groupSegments([
      s(4),
      for (var i = 0; i < 8; i++) ...[s(8), s(5.5)],
      s(3),
    ]);
    expect(g.map((e) => e.$1), [1, 8, 1]);
    expect(g[1].$2.map((e) => e.speed), [8, 5.5]);
  });

  test('every built-in program keeps all its steps when grouped', () {
    for (final p in builtInPrograms) {
      final n = groupSegments(
        p.segments,
      ).fold(0, (a, e) => a + e.$1 * e.$2.length);
      expect(n, p.segments.length, reason: p.id);
    }
  });

  test('favourites belong to a profile and survive a reload', () async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    final s = SettingsStore()..toggleFavorite('b_hiit');
    expect(SettingsStore().favorites, ['b_hiit']);
    prefs.setString('profile', 'other');
    s.reload();
    expect(s.favorites, isEmpty);
    prefs.setString('profile', '');
    s
      ..reload()
      ..toggleFavorite('b_hiit');
    expect(SettingsStore().favorites, isEmpty);
  });

  test('beeps announce the next speed, then mark the change', () async {
    final beeps = <int>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('stride_free/cue'), (
      c,
    ) async {
      beeps.add(c.arguments as int);
      return null;
    });
    SharedPreferences.setMockInitialValues({'countdown': false});
    prefs = await SharedPreferences.getInstance();
    var now = DateTime(2026);
    final dev = DeviceManager()..treadmill = (Fake()..maxSpeed = 12);
    final settings = SettingsStore()..update(limit: 8);
    final wc = WorkoutController(dev, settings, HistoryStore())
      ..clock = () => now;
    final p = WorkoutProgram(
      id: 'x',
      name: 'x',
      segments: [
        Segment(durationSec: 20, speed: 5),
        Segment(durationSec: 20, speed: 12),
      ],
    );
    await wc.begin(program: p);
    await pumpEventQueue();
    dev.last = const TreadmillData(speedKmh: 5);
    expect(wc.effectiveSpeed(p.segments[1]), 8); // what the screen announces
    for (var i = 0; i < 22; i++) {
      now = now.add(const Duration(seconds: 1));
      wc.debugTick();
    }
    expect(beeps, [130, 130, 130, 500]);
    expect(wc.targetSpeed, 8);
    wc.dispose();
  });

  for (final size in const [Size(411, 914), Size(360, 640), Size(914, 411)]) {
    testWidgets('speed buttons are on screen without scrolling at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'countdown': false});
      prefs = await SharedPreferences.getInstance();
      final dev = DeviceManager();
      final t = Fake()..maxSpeed = 12;
      dev.treadmill = t;
      final settings = SettingsStore();
      final wc = WorkoutController(dev, settings, HistoryStore());
      await wc.begin(program: builtInPrograms[1]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: dev),
            ChangeNotifierProvider.value(value: wc),
          ],
          child: const MaterialApp(home: WorkoutScreen()),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      for (final icon in [Icons.add_rounded, Icons.remove_rounded]) {
        final r = tester.getRect(find.byIcon(icon).first);
        expect((Offset.zero & size).contains(r.center), isTrue);
      }
      expect(
        tester.getRect(find.byType(PhasePanel)).bottom,
        lessThan(tester.getRect(find.byIcon(Icons.add_rounded).first).top),
      );
      final before = wc.targetSpeed;
      await tester.tap(find.byIcon(Icons.add_rounded).first);
      expect(wc.targetSpeed, before + settings.speedStep);
      await tester.pumpWidget(const SizedBox());
      wc.dispose();
    });
  }
}
