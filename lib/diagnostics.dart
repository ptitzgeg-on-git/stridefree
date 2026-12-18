// Bluetooth diagnostic logging.
//
// The log is deliberately written as plain text so it can be inspected and
// shared easily. It lives in the app's private storage; the settings screen
// provides export and delete actions.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// A single diagnostic log file, shared by the whole app.
///
/// Logging is off until [startNewSession] or [init] is called. Disabling it
/// ([stop]) closes the file but keeps it on disk; starting a new session
/// replaces the old file. The settings UI is responsible for the user-facing
/// confirmation and for persisting the enabled state.
class DiagnosticsLog {
  DiagnosticsLog({
    Future<Directory> Function()? directoryProvider,
    Future<String> Function()? headerBuilder,
    this.maxBytes = defaultMaxBytes,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory,
       _headerBuilder = headerBuilder ?? _defaultHeader;

  static final DiagnosticsLog instance = DiagnosticsLog();

  /// The log is capped at 10 MiB, matching the reference implementation.
  static const defaultMaxBytes = 10 * 1024 * 1024;
  static const _fileName = 'stridefree_diagnostics.txt';

  final Future<Directory> Function() _directoryProvider;
  final Future<String> Function() _headerBuilder;

  /// Maximum file size. Logging stops before a line would exceed it.
  final int maxBytes;

  /// Called once when [maxBytes] is reached. The logger is already disabled.
  void Function()? onLimitReached;

  /// Browsers have no file system: the log lives in memory for the session.
  StringBuffer? _memory;

  IOSink? _sink;
  bool _enabled = false;
  bool _limitReached = false;
  int _bytesWritten = 0;
  Future<void> _writes = Future.value();

  /// True while new events are being written to the log.
  bool get isEnabled => _enabled;

  /// Appends a session header to an existing log, or creates the log if needed.
  ///
  /// This is used on startup when logging was left enabled: the previous log is
  /// kept (unlike [startNewSession]), so a crash does not erase evidence. It
  /// returns false when logging is not supported or the file cannot be opened.
  Future<bool> init({required bool enabled}) async {
    if (!enabled) {
      await stop();
      return true;
    }
    if (kIsWeb) return _startMemory();
    try {
      _enabled = false;
      await _closeSink();
      final file = await _resolveFile();
      final header = await _buildHeader();
      await _open(file, header, append: true);
      _enabled = true;
      return true;
    } catch (_) {
      _enabled = false;
      await _closeSink();
      return false;
    }
  }

  /// Starts a fresh log, replacing the previous one. Callers should warn the
  /// user before invoking this.
  Future<bool> startNewSession() async {
    if (kIsWeb) return _startMemory();
    try {
      _enabled = false;
      await _closeSink();
      final file = await _resolveFile();
      if (await file.exists()) await file.delete();
      final header = await _buildHeader();
      await _open(file, header, append: false);
      _enabled = true;
      return true;
    } catch (_) {
      _enabled = false;
      await _closeSink();
      return false;
    }
  }

  Future<bool> _startMemory() async {
    final header = await _buildHeader();
    _memory = StringBuffer()..writeln(header);
    _bytesWritten = header.length;
    _limitReached = false;
    _enabled = true;
    return true;
  }

  /// Stops logging while preserving the file for export or manual deletion.
  Future<void> stop() async {
    _enabled = false;
    await _closeSink();
  }

  /// Whether a diagnostic log file exists.
  Future<bool> hasLogFile() async {
    if (kIsWeb) return _memory != null;
    try {
      final file = await _resolveFile();
      return await file.exists();
    } catch (_) {
      return false;
    }
  }

  /// Reads the complete log as UTF-8 text, flushing any pending writes first.
  Future<String?> readLogText() async {
    if (kIsWeb) return _memory?.toString();
    await _writes;
    try {
      final file = await _resolveFile();
      if (!await file.exists()) return null;
      await _sink?.flush();
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// Deletes the log and stops logging.
  Future<bool> deleteLog() async {
    await stop();
    if (kIsWeb) {
      _memory = null;
      return true;
    }
    try {
      final file = await _resolveFile();
      if (await file.exists()) await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Appends an event line. Cheap and safe to call while logging is disabled.
  void event(String tag, String message) {
    // Build with --dart-define=TRACE=true to follow the events over adb.
    if (const bool.fromEnvironment('TRACE')) debugPrint('[$tag] $message');
    if (!_enabled) return;
    final line = formatLine(DateTime.now(), tag, message);
    if (kIsWeb) {
      _memory?.writeln(line);
      _bytesWritten += line.length + 1;
      if (_bytesWritten > maxBytes) {
        _enabled = false;
        onLimitReached?.call();
      }
      return;
    }
    _writes = _writes
        .then((_) async {
          if (!_enabled || _limitReached) return;
          final sink = _sink;
          if (sink == null) return;
          final bytes = utf8.encode('$line\n').length;
          if (_bytesWritten + bytes > maxBytes) {
            _limitReached = true;
            _enabled = false;
            _sink = null;
            try {
              sink.writeln(
                formatLine(
                  DateTime.now(),
                  'LOG',
                  'size limit reached; logging stopped',
                ),
              );
              await sink.flush();
              await sink.close();
            } catch (_) {
              // The diagnostic log must not affect the app.
            }
            onLimitReached?.call();
            return;
          }
          sink.writeln(line);
          _bytesWritten += bytes;
          await sink.flush();
        })
        .catchError((Object _) {});
  }

  /// Waits until all queued lines have been written.
  Future<void> flush() async {
    await _writes;
    await _sink?.flush();
  }

  static String formatLine(DateTime time, String tag, String message) {
    final safe = message.replaceAll('\r', ' ').replaceAll('\n', ' ');
    return '${_timestamp(time)} [$tag] $safe';
  }

  Future<void> _open(File file, String header, {required bool append}) async {
    final sink = file.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    _sink = sink;
    _limitReached = false;
    sink.writeln(header);
    await sink.flush();
    _bytesWritten = await file.length();
  }

  Future<void> _closeSink() async {
    await _writes;
    final sink = _sink;
    _sink = null;
    if (sink == null) return;
    try {
      await sink.flush();
      await sink.close();
    } catch (_) {
      // Closing a diagnostic file must never affect the app.
    }
  }

  Future<File> _resolveFile() async {
    final base = await _directoryProvider();
    final dir = Directory('${base.path}/logs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$_fileName');
  }

  Future<String> _buildHeader() async {
    try {
      return await _headerBuilder();
    } catch (_) {
      return '===== StrideFree diagnostic log =====';
    }
  }

  static Future<Directory> _defaultDirectory() =>
      getApplicationSupportDirectory();

  static Future<String> _defaultHeader() async {
    final info = await PackageInfo.fromPlatform();
    final now = DateTime.now();
    final platform = kIsWeb
        ? 'web'
        : '${Platform.operatingSystem} (${Platform.operatingSystemVersion})';
    return '===== StrideFree diagnostic log =====\n'
        'Session: ${_timestamp(now)} (${now.timeZoneName})\n'
        'App: ${info.appName} ${info.version}+${info.buildNumber}\n'
        'Platform: $platform\n'
        '====================================';
  }

  static String _timestamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }
}

/// Formats raw Bluetooth bytes for the diagnostic log.
String hexBytes(Iterable<int> bytes) =>
    bytes.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0')).join(' ');
