// Optional: copies finished workouts to Android's Health Connect, where Google
// Health, Samsung Health and others read them. Off until enabled per profile.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';

import 'diagnostics.dart';
import 'models.dart';
import 'state.dart';

/// What HealthStore needs from the platform (replaceable in tests).
class HealthWriter {
  static const _types = [
    HealthDataType.WORKOUT,
    HealthDataType.STEPS,
    HealthDataType.DISTANCE_DELTA,
    HealthDataType.TOTAL_CALORIES_BURNED,
  ];
  final _health = Health();

  Future<bool> authorize() async {
    await _health.configure();
    if (!await _health.isHealthConnectAvailable()) return false;
    return _health.requestAuthorization(
      _types,
      permissions: List.filled(_types.length, HealthDataAccess.WRITE),
    );
  }

  /// The record ids make it safe to send the same workout twice.
  Future<bool> write(WorkoutSession s) async {
    final end = s.start.add(Duration(seconds: s.durationSec));
    final id = 'stridefree-${s.id}';
    final meters = (s.distanceKm * 1000).round(), kcal = s.kcal.round();
    final ok = await _health.writeWorkoutData(
      activityType: s.avgSpeed >= 7.5
          ? HealthWorkoutActivityType.RUNNING_TREADMILL
          : HealthWorkoutActivityType.WALKING, // there is no treadmill variant
      start: s.start,
      end: end,
      totalDistance: meters > 0 ? meters : null,
      totalEnergyBurned: kcal > 0 ? kcal : null,
      title: s.title,
      clientRecordId: id,
      clientRecordVersion: 1,
    );
    final steps = s.steps ?? 0;
    if (!ok || steps <= 0) return ok;
    return _health.writeHealthData(
      value: steps.toDouble(),
      type: HealthDataType.STEPS,
      startTime: s.start,
      endTime: end,
      clientRecordId: '$id:steps',
      clientRecordVersion: 1,
    );
  }
}

class HealthStore extends ChangeNotifier {
  final ProfileStore profiles;
  final HistoryStore history;
  final HealthWriter writer;
  bool _sending = false;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  HealthStore(this.profiles, this.history, {HealthWriter? writer})
    : writer = writer ?? HealthWriter() {
    history.addListener(_send);
    _send();
  }

  @override
  void dispose() {
    history.removeListener(_send);
    super.dispose();
  }

  String _key(String k) => profileKey(profiles.current.id, k);

  bool get enabled => prefs.getBool(_key('health')) ?? false;

  /// Returns false if Health Connect is missing or access was refused.
  Future<bool> setEnabled(bool on) async {
    final key = _key('health');
    if (on) {
      try {
        if (!await writer.authorize()) return false;
      } catch (e) {
        DiagnosticsLog.instance.event('HEALTH', 'Authorization failed: $e');
        return false;
      }
    }
    await prefs.setBool(key, on);
    notifyListeners();
    if (on) unawaited(_send());
    return true;
  }

  /// Sends what hasn't been sent yet, past workouts included.
  Future<void> _send() async {
    if (_sending || !supported || !enabled) return;
    _sending = true;
    final key = _key('healthSent');
    try {
      final sent = {...?prefs.getStringList(key)};
      for (final s in history.sessions.toList()) {
        // Imported workouts are in Health already, or belong elsewhere.
        if (s.source != null || s.durationSec < 1 || sent.contains(s.id)) {
          continue;
        }
        if (!await writer.write(s)) break; // access withdrawn: retried later
        sent.add(s.id);
        await prefs.setStringList(key, sent.toList());
      }
    } catch (e) {
      DiagnosticsLog.instance.event('HEALTH', 'Write failed: $e');
    } finally {
      _sending = false;
    }
  }
}
