// Short tones over whatever is playing (music, video), at the media volume.
import 'package:flutter/services.dart';

const _channel = MethodChannel('stride_free/cue');

/// Android only; silent elsewhere.
Future<void> beep({bool long = false}) async {
  try {
    await _channel.invokeMethod('beep', long ? 500 : 130);
  } on MissingPluginException {
    // no tone on this platform
  }
}
