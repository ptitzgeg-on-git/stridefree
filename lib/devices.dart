// Bluetooth device layer: FTMS treadmill, heart rate strap and demo (simulated) treadmill.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'diagnostics.dart';
import 'fitshow.dart';
import 'l10n.dart';
import 'models.dart';

/// flutter_blue_plus license: free for personal / non-profit use.
/// Publishing the app as a commercial company requires [License.commercial].
const kBleLicense = License.nonprofit;

// Bluetooth SIG standard UUIDs
final ftmsService = Guid('1826');
final treadmillDataChar = Guid('2ACD');
final controlPointChar = Guid('2AD9');
final speedRangeChar = Guid('2AD4');
final inclineRangeChar = Guid('2AD5');
final trainingStatusChar = Guid('2AD3');
final machineStatusChar = Guid('2ADA');
final hrService = Guid('180D');
final hrMeasurementChar = Guid('2A37');

abstract class Treadmill {
  String get name;
  bool get isDemo => false;
  Stream<TreadmillData> get data;
  Stream<bool> get connection;

  double minSpeed = 1.0;
  double maxSpeed = 16.0;
  double minIncline = 0;
  double maxIncline = 15;
  bool supportsIncline = true;

  /// false: the treadmill doesn't accept commands from the app (it only sends data).
  /// It is then operated with its own buttons; the app still records.
  bool get controllable => true;

  /// True when the driver can tell when the belt actually starts after [start].
  /// Some FTMS treadmills echo the target speed during their own countdown, so
  /// the speed itself is not a reliable start signal.
  bool get supportsStartDetection => false;

  /// Completes when the belt actually starts after [start].
  /// Drivers without start detection complete immediately.
  Future<void> waitForStart() async {}

  Future<void> start();
  Future<void> pause();
  Future<void> stop();
  Future<void> setSpeed(double kmh);
  Future<void> setIncline(double pct);
  Future<void> disconnect();
}

// ---------------------------------------------------------------------------
// FTMS parser (Fitness Machine Service, Treadmill Data 0x2ACD)
// ---------------------------------------------------------------------------

class _Reader {
  final List<int> b;
  int i = 0;
  _Reader(this.b);
  bool has(int n) => i + n <= b.length;
  int u8() => b[i++];
  int u16() {
    final v = b[i] | (b[i + 1] << 8);
    i += 2;
    return v;
  }

  int s16() {
    final v = u16();
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  int u24() {
    final v = b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);
    i += 3;
    return v;
  }
}

@visibleForTesting
TreadmillData parseTreadmillData(List<int> bytes) {
  if (bytes.length < 2) return const TreadmillData();
  final r = _Reader(bytes);
  final flags = r.u16();
  bool f(int bit) => (flags & (1 << bit)) != 0;

  double? speed, incline;
  int? dist, kcal, hr, elapsed, steps;
  try {
    if (!f(0) && r.has(2)) speed = r.u16() / 100.0; // bit0=0 → speed present
    if (f(1) && r.has(2)) r.u16(); // average speed
    if (f(2) && r.has(3)) dist = r.u24();
    if (f(3) && r.has(4)) {
      incline = r.s16() / 10.0;
      r.s16(); // ramp angle
    }
    if (f(4) && r.has(4)) {
      r.u16();
      r.u16(); // elevation gain +/-
    }
    if (f(5) && r.has(1)) r.u8(); // instantaneous pace
    if (f(6) && r.has(1)) r.u8(); // average pace
    if (f(7) && r.has(5)) {
      kcal = r.u16();
      r.u16();
      r.u8();
    }
    if (f(8) && r.has(1)) hr = r.u8();
    if (f(9) && r.has(1)) r.u8(); // MET
    if (f(10) && r.has(2)) elapsed = r.u16();
    if (f(11) && r.has(2)) r.u16(); // remaining time
    if (f(12) && r.has(4)) {
      r.u16(); // force on belt
      r.u16(); // power
    }
    // Step count (24-bit), sent by walking treadmills such as Mobvoi.
    if (f(13) && r.has(3)) steps = r.u24();
  } catch (_) {
    // Short / non-standard packets: continue with what was parsed
  }
  return TreadmillData(
    speedKmh: speed,
    inclinePct: incline,
    totalDistanceM: dist,
    kcal: (kcal != null && kcal != 0xFFFF) ? kcal : null,
    heartRate: (hr != null && hr > 0) ? hr : null,
    elapsedS: elapsed,
    steps: steps,
  );
}

@visibleForTesting
int parseHeartRate(List<int> b) {
  if (b.length < 2) return 0;
  final is16 = (b[0] & 0x01) != 0;
  if (is16 && b.length >= 3) return b[1] | (b[2] << 8);
  return b[1];
}

/// Compact, human-readable summary used in the Bluetooth diagnostic log.
String _dataSummary(TreadmillData d) => [
  if (d.speedKmh != null) 'speed=${d.speedKmh}',
  if (d.inclinePct != null) 'incline=${d.inclinePct}',
  if (d.totalDistanceM != null) 'distance=${d.totalDistanceM}m',
  if (d.kcal != null) 'kcal=${d.kcal}',
  if (d.heartRate != null) 'hr=${d.heartRate}',
  if (d.elapsedS != null) 'elapsed=${d.elapsedS}s',
  if (d.steps != null) 'steps=${d.steps}',
].join(' ');

// ---------------------------------------------------------------------------
// FTMS Control Point (0x2AD9) protocol — Bluetooth-independent, testable
// ---------------------------------------------------------------------------

/// FTMS Control Point result codes (response: 0x80, request opcode, result).
const ftmsSuccess = 0x01;
const ftmsOpNotSupported = 0x02;
const ftmsInvalidParameter = 0x03;
const ftmsOperationFailed = 0x04;
const ftmsControlNotPermitted = 0x05;

/// Sends commands in order and waits for the treadmill's acknowledgement (indication).
///
/// Many treadmills silently ignore commands until "Request Control" (0x00) has
/// been answered with success; some revoke control over time and return
/// "Control Not Permitted". This class re-requests control when needed and
/// retries the command once. If no response arrives (some treadmills never send one)
/// it continues after a timeout.
class FtmsControl {
  final Future<void> Function(List<int> bytes) _write;
  final Duration timeout;
  bool _granted = false;
  bool _refused = false;
  Future<void> _queue = Future.value();
  Completer<List<int>>? _pending;
  int? _pendingOp;

  FtmsControl(
    this._write,
    Stream<List<int>> indications, {
    this.timeout = const Duration(milliseconds: 1500),
  }) {
    indications.listen(_onIndication);
  }

  /// Whether the treadmill explicitly denied control (a response arrived and failed).
  bool get refused => _refused;

  /// Result of the last command (null: no response).
  int? lastResult;

  void _onIndication(List<int> v) {
    if (v.length >= 3 && v[0] == 0x80 && v[1] == _pendingOp) {
      final p = _pending;
      if (p != null && !p.isCompleted) p.complete(v);
    }
  }

  /// Writes the command and returns the response's result code (null on timeout).
  Future<int?> _send(List<int> cmd) async {
    _pendingOp = cmd.first;
    DiagnosticsLog.instance.event('FTMS', 'TX control ${hexBytes(cmd)}');
    final c = _pending = Completer<List<int>>();
    try {
      await _write(cmd);
    } catch (e) {
      DiagnosticsLog.instance.event('FTMS', 'TX control error: $e');
      debugPrint('FTMS yazma hatası: $e');
      return null;
    }
    try {
      final r = await c.future.timeout(timeout);
      DiagnosticsLog.instance.event(
        'FTMS',
        'RX control op=${cmd.first} result=${r[2]}',
      );
      return r[2];
    } on TimeoutException {
      DiagnosticsLog.instance.event(
        'FTMS',
        'RX control timeout op=${cmd.first}',
      );
      return null;
    } finally {
      _pending = null;
      _pendingOp = null;
    }
  }

  Future<void> _requestControl() async {
    final r = await _send([0x00]);
    // If no response ever arrives, control is assumed (some treadmills send no indications).
    _granted = r == null || r == ftmsSuccess;
    _refused = r != null && r != ftmsSuccess;
  }

  /// Called once after connecting.
  Future<void> init() => _enqueue(_requestControl);

  /// Queues the command; requests control first if needed, and if control was revoked
  /// re-requests it once and retries. Returns the result code.
  Future<int?> command(List<int> cmd) {
    final done = Completer<int?>();
    _enqueue(() async {
      if (!_granted) await _requestControl();
      var r = await _send(cmd);
      if (r == ftmsControlNotPermitted) {
        await _requestControl();
        r = await _send(cmd);
      }
      if (r == ftmsSuccess) _refused = false;
      lastResult = r;
      done.complete(r);
    });
    return done.future;
  }

  Future<void> _enqueue(Future<void> Function() job) {
    final next = _queue.then((_) => job());
    _queue = next.catchError((Object e) => debugPrint('FTMS: $e'));
    return next;
  }
}

/// Rounds speed to the treadmill's reported increment (Supported Speed Range, 0.01 km/h units).
@visibleForTesting
int ftmsSpeedValue(
  double kmh, {
  double min = 0,
  double max = 99,
  double step = 0.01,
}) {
  final s = step <= 0 ? 0.01 : step;
  final snapped = min + ((kmh.clamp(min, max) - min) / s).round() * s;
  return (snapped.clamp(min, max) * 100).round();
}

// ---------------------------------------------------------------------------
// Real FTMS treadmill
// ---------------------------------------------------------------------------

/// Connects, discovers services and picks the right driver:
/// standard FTMS if available, otherwise the proprietary FitShow protocol.
Future<Treadmill> connectAnyTreadmill(
  BluetoothDevice device, {
  required int age,
  required double weightKg,
  bool fitshowMiles = false,
  bool preferFitShow = false,
}) async {
  await device.connect(
    license: kBleLicense,
    timeout: const Duration(seconds: 15),
  );
  DiagnosticsLog.instance.event(
    'BLE',
    'Bluetooth device connected: name="${device.platformName}" '
        'adv="${device.advName}" id=${device.remoteId}',
  );
  try {
    final services = await device.discoverServices();
    DiagnosticsLog.instance.event(
      'BLE',
      'Services: ${services.map((s) => s.uuid.str).join(', ')}',
    );
    final ftms = services.where((s) => s.uuid == ftmsService).firstOrNull;
    if (ftms != null && !preferFitShow) {
      DiagnosticsLog.instance.event('FTMS', 'Selected standard FTMS driver');
      return await FtmsTreadmill.attach(device, ftms);
    }
    final fs = await FitShowTreadmill.tryAttach(
      device,
      services,
      age: age,
      weightKg: weightKg,
      miles: fitshowMiles,
    );
    if (fs != null) {
      DiagnosticsLog.instance.event('FITSHOW', 'Selected FitShow driver');
      return fs;
    }
    if (ftms != null) {
      DiagnosticsLog.instance.event(
        'FTMS',
        'Selected standard FTMS driver (FitShow unavailable)',
      );
      return await FtmsTreadmill.attach(device, ftms);
    }
  } catch (e) {
    DiagnosticsLog.instance.event('BLE', 'Treadmill attach failed: $e');
    await device.disconnect();
    rethrow;
  }
  DiagnosticsLog.instance.event('BLE', 'No supported treadmill protocol found');
  await device.disconnect();
  throw Exception(l10n.noSupportedTreadmillProtocolFound);
}

/// Whether FTMS treadmill data proves that the belt is already moving.
/// `speed` is intentionally not used: treadmills may report the target speed
/// while they are still in their own countdown.
@visibleForTesting
bool treadmillDataStarted(TreadmillData d) =>
    (d.elapsedS ?? 0) > 0 || (d.totalDistanceM ?? 0) > 0;

class FtmsTreadmill extends Treadmill {
  final BluetoothDevice device;
  FtmsControl? _ctl;
  double _speedStep = 0.01;
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final List<StreamSubscription> _subs = [];
  TreadmillData _merged = const TreadmillData();
  bool _supportsStartDetection = false;
  bool _awaitingStart = false;
  Completer<void>? _startCompleter;

  FtmsTreadmill._(this.device);

  @override
  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : (device.advName.isNotEmpty ? device.advName : device.remoteId.str);

  @override
  Stream<TreadmillData> get data => _data.stream;
  @override
  Stream<bool> get connection => _conn.stream;

  @override
  bool get supportsStartDetection => _supportsStartDetection;

  @override
  Future<void> waitForStart() {
    if (!_supportsStartDetection) return Future<void>.value();
    final c = _startCompleter;
    if (c == null || c.isCompleted) return Future<void>.value();
    return c.future;
  }

  void _started() {
    if (!_awaitingStart) return;
    _awaitingStart = false;
    final c = _startCompleter;
    if (c != null && !c.isCompleted) c.complete();
  }

  static Future<FtmsTreadmill> attach(
    BluetoothDevice device,
    BluetoothService ftms,
  ) async {
    final t = FtmsTreadmill._(device);
    await t._setup(ftms);
    return t;
  }

  Future<void> _setup(BluetoothService ftms) async {
    DiagnosticsLog.instance.event(
      'FTMS',
      'Setup name="$name" id=${device.remoteId}',
    );
    _subs.add(
      device.connectionState.listen((s) {
        DiagnosticsLog.instance.event('FTMS', 'Connection state: $s');
        _conn.add(s == BluetoothConnectionState.connected);
      }),
    );

    BluetoothCharacteristic? find(Guid g) =>
        ftms.characteristics.where((c) => c.uuid == g).firstOrNull;

    final dataC = find(treadmillDataChar);
    if (dataC != null) {
      _subs.add(
        dataC.onValueReceived.listen((v) {
          final parsed = parseTreadmillData(v);
          final summary = _dataSummary(parsed);
          DiagnosticsLog.instance.event(
            'FTMS',
            'RX data ${hexBytes(v)}${summary.isEmpty ? '' : ' -> $summary'}',
          );
          if (parsed.elapsedS != null || parsed.totalDistanceM != null) {
            _supportsStartDetection = true;
          }
          if (treadmillDataStarted(parsed)) _started();
          _merged = _merged.merge(parsed);
          _data.add(_merged);
        }),
      );
      await dataC.setNotifyValue(true);
      DiagnosticsLog.instance.event('FTMS', 'Treadmill data notifications on');
    }

    final sr = find(speedRangeChar);
    if (sr != null) {
      try {
        final raw = await sr.read();
        DiagnosticsLog.instance.event(
          'FTMS',
          'RX speed range ${hexBytes(raw)}',
        );
        final r = _Reader(raw);
        if (r.has(4)) {
          minSpeed = r.u16() / 100;
          maxSpeed = r.u16() / 100;
        }
        if (r.has(2)) _speedStep = r.u16() / 100;
        DiagnosticsLog.instance.event(
          'FTMS',
          'Speed range min=$minSpeed max=$maxSpeed step=$_speedStep',
        );
      } catch (e) {
        DiagnosticsLog.instance.event('FTMS', 'Speed range read failed: $e');
      }
    }
    final ir = find(inclineRangeChar);
    supportsIncline = ir != null;
    if (ir != null) {
      try {
        final raw = await ir.read();
        DiagnosticsLog.instance.event(
          'FTMS',
          'RX incline range ${hexBytes(raw)}',
        );
        final r = _Reader(raw);
        if (r.has(4)) {
          minIncline = r.s16() / 10;
          maxIncline = r.s16() / 10;
          // Some treadmills expose the range as 0..0: no motorized incline.
          supportsIncline = maxIncline > minIncline;
        }
        DiagnosticsLog.instance.event(
          'FTMS',
          'Incline range min=$minIncline max=$maxIncline',
        );
      } catch (e) {
        DiagnosticsLog.instance.event('FTMS', 'Incline range read failed: $e');
      }
    }

    // What happened on the treadmill itself. "Started" (0x04) comes at the end of
    // its countdown, long before the counters move.
    for (final (c, label) in [
      (find(machineStatusChar), 'machine status'),
      (find(trainingStatusChar), 'training status'),
    ]) {
      if (c == null) continue;
      try {
        _subs.add(
          c.onValueReceived.listen(
            (v) {
              DiagnosticsLog.instance.event('FTMS', 'RX $label ${hexBytes(v)}');
              if (c.uuid == machineStatusChar && v.isNotEmpty && v[0] == 0x04) {
                _started();
              }
            },
          ),
        );
        await c.setNotifyValue(true);
      } catch (e) {
        DiagnosticsLog.instance.event('FTMS', '$label unavailable: $e');
      }
    }

    final cp = find(controlPointChar);
    if (cp != null) {
      final ind = StreamController<List<int>>.broadcast();
      _subs.add(
        cp.onValueReceived.listen((v) {
          DiagnosticsLog.instance.event('FTMS', 'RX control ${hexBytes(v)}');
          ind.add(v);
        }),
      );
      try {
        await cp.setNotifyValue(true); // indication: command responses
        DiagnosticsLog.instance.event('FTMS', 'Control point notifications on');
      } catch (e) {
        DiagnosticsLog.instance.event(
          'FTMS',
          'Control point notification setup failed: $e',
        );
        debugPrint('FTMS control point bildirimi açılamadı: $e');
      }
      // The standard asks for "write with response", but some treadmills (e.g.
      // Mobvoi) only offer "write without response". Android rejects the wrong
      // kind, and every command would be lost.
      final noResponse =
          !cp.properties.write && cp.properties.writeWithoutResponse;
      DiagnosticsLog.instance.event(
        'FTMS',
        'Control point write mode: ${noResponse ? 'without' : 'with'} response',
      );
      _ctl = FtmsControl(
        (b) => cp.write(b, withoutResponse: noResponse),
        ind.stream,
      );
      await _ctl!.init(); // Request Control
    } else {
      DiagnosticsLog.instance.event('FTMS', 'No control point characteristic');
    }
  }

  /// Without a control point, or if control was denied, the treadmill only sends data.
  @override
  bool get controllable => _ctl != null && !_ctl!.refused;

  Future<void> _cmd(List<int> bytes) async {
    final r = await _ctl?.command(bytes);
    if (r != null && r != ftmsSuccess) {
      DiagnosticsLog.instance.event(
        'FTMS',
        'Command ${bytes.first} rejected: result=$r',
      );
      debugPrint('FTMS komutu ${bytes.first} reddedildi: sonuç $r');
    }
  }

  @override
  Future<void> start() async {
    DiagnosticsLog.instance.event('FTMS', 'Start requested');
    _awaitingStart = true;
    _startCompleter = Completer<void>();
    await _cmd([0x07]);
    if (!_supportsStartDetection) {
      _awaitingStart = false;
      final c = _startCompleter;
      if (c != null && !c.isCompleted) c.complete();
    }
  }

  @override
  Future<void> pause() {
    DiagnosticsLog.instance.event('FTMS', 'Pause requested');
    return _cmd([0x08, 0x02]);
  }

  @override
  Future<void> stop() {
    DiagnosticsLog.instance.event('FTMS', 'Stop requested');
    return _cmd([0x08, 0x01]);
  }

  @override
  Future<void> setSpeed(double kmh) {
    final v = ftmsSpeedValue(
      kmh,
      min: minSpeed,
      max: maxSpeed,
      step: _speedStep,
    );
    DiagnosticsLog.instance.event(
      'FTMS',
      'Target speed requested: $kmh km/h -> $v (0.01 km/h)',
    );
    return _cmd([0x02, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> setIncline(double pct) {
    if (!supportsIncline) return Future.value();
    var v = (pct.clamp(minIncline, maxIncline) * 10).round();
    if (v < 0) v += 0x10000;
    DiagnosticsLog.instance.event(
      'FTMS',
      'Target incline requested: $pct% -> $v (0.1%)',
    );
    return _cmd([0x03, v & 0xFF, (v >> 8) & 0xFF]);
  }

  @override
  Future<void> disconnect() async {
    DiagnosticsLog.instance.event('FTMS', 'Disconnect: $name');
    for (final s in _subs) {
      await s.cancel();
    }
    try {
      await device.disconnect();
    } catch (_) {}
    _conn.add(false);
  }
}

// ---------------------------------------------------------------------------
// Demo treadmill – for trying the app without a device
// ---------------------------------------------------------------------------

class SimulatedTreadmill extends Treadmill {
  final _data = StreamController<TreadmillData>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final _rnd = Random();
  Timer? _timer;
  double _speed = 0, _target = 0, _incline = 0, _targetIncline = 0, _dist = 0;
  bool _running = false;

  SimulatedTreadmill() {
    maxSpeed = 18;
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
  }

  @override
  String get name => l10n.demoTreadmill;
  @override
  bool get isDemo => true;
  @override
  Stream<TreadmillData> get data => _data.stream;
  @override
  Stream<bool> get connection => _conn.stream;

  void _tick() {
    final goal = _running ? _target : 0.0;
    final d = goal - _speed;
    _speed += d.abs() < 0.25 ? d : 0.25 * d.sign; // realistic acceleration
    final di = _targetIncline - _incline;
    _incline += di.abs() < 0.5 ? di : 0.5 * di.sign;
    _dist += _speed / 3.6 * 0.5;
    final hr = _speed < 0.5
        ? null
        : (70 + _speed * 8 + _incline * 2 + _rnd.nextInt(4)).round();
    _data.add(
      TreadmillData(
        speedKmh: double.parse(_speed.toStringAsFixed(2)),
        inclinePct: _incline,
        totalDistanceM: _dist.round(),
        heartRate: hr,
      ),
    );
  }

  @override
  Future<void> start() async {
    _running = true;
    if (_target < minSpeed) _target = 3.0;
  }

  @override
  Future<void> pause() async => _running = false;
  @override
  Future<void> stop() async {
    _running = false;
    _target = 0;
    _targetIncline = 0;
  }

  @override
  Future<void> setSpeed(double kmh) async =>
      _target = kmh.clamp(minSpeed, maxSpeed);
  @override
  Future<void> setIncline(double pct) async =>
      _targetIncline = pct.clamp(minIncline, maxIncline);

  @override
  Future<void> disconnect() async {
    _timer?.cancel();
    _conn.add(false);
  }
}

// ---------------------------------------------------------------------------
// Heart rate strap (standard Heart Rate Service 0x180D)
// ---------------------------------------------------------------------------

class HeartRateMonitor {
  final BluetoothDevice device;
  final _hr = StreamController<int>.broadcast();
  final List<StreamSubscription> _subs = [];

  HeartRateMonitor._(this.device);

  String get name => device.platformName.isNotEmpty
      ? device.platformName
      : l10n.heartRateStrap;
  Stream<int> get heartRate => _hr.stream;

  static Future<HeartRateMonitor> connect(BluetoothDevice device) async {
    final m = HeartRateMonitor._(device);
    DiagnosticsLog.instance.event(
      'HR',
      'Connect name="${device.platformName}" id=${device.remoteId}',
    );
    await device.connect(
      license: kBleLicense,
      timeout: const Duration(seconds: 15),
    );
    DiagnosticsLog.instance.event('HR', 'Bluetooth connected');
    final services = await device.discoverServices();
    final svc = services.where((s) => s.uuid == hrService).firstOrNull;
    final c = svc?.characteristics
        .where((c) => c.uuid == hrMeasurementChar)
        .firstOrNull;
    if (c == null) {
      DiagnosticsLog.instance.event('HR', 'No heart-rate service found');
      await device.disconnect();
      throw Exception(l10n.noHeartRateServiceFound);
    }
    m._subs.add(
      device.connectionState.listen((s) {
        DiagnosticsLog.instance.event('HR', 'Connection state: $s');
      }),
    );
    m._subs.add(
      c.onValueReceived.listen((v) {
        final bpm = parseHeartRate(v);
        DiagnosticsLog.instance.event('HR', 'RX ${hexBytes(v)} -> $bpm bpm');
        m._hr.add(bpm);
      }),
    );
    await c.setNotifyValue(true);
    DiagnosticsLog.instance.event('HR', 'Heart-rate notifications on');
    return m;
  }

  Future<void> disconnect() async {
    DiagnosticsLog.instance.event('HR', 'Disconnect: $name');
    for (final s in _subs) {
      await s.cancel();
    }
    try {
      await device.disconnect();
    } catch (_) {}
  }
}
