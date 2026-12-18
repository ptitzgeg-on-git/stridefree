// Short tones and the coach's recorded phrases, over whatever is playing
// (music, video), at the media volume.
import 'package:flutter/services.dart';

const _channel = MethodChannel('stride_free/cue');

/// Android only; silent elsewhere.
Future<void> beep({bool long = false}) => _call('beep', long ? 500 : 130);

/// Plays phrases from assets/coach one after the other, lowering the music.
/// [now] drops what was still waiting to be said.
Future<void> say(List<String> ids, {bool now = false}) =>
    _call('say', {'ids': ids, 'now': now});

/// Stops talking.
Future<void> hush() => _call('hush', null);

Future<void> _call(String method, Object? args) async {
  try {
    await _channel.invokeMethod(method, args);
  } on MissingPluginException {
    // no sound on this platform
  }
}
