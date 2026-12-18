package com.stridefree.stride_free

import android.media.AudioManager
import android.media.ToneGenerator
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var tones: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stride_free/cue")
            .setMethodCallHandler { call, result ->
                try {
                    val t = tones ?: ToneGenerator(AudioManager.STREAM_MUSIC, 90).also { tones = it }
                    t.startTone(ToneGenerator.TONE_DTMF_S, call.arguments as Int)
                } catch (_: RuntimeException) {
                    // no audio track left: the screen and the vibration still tell
                }
                result.success(null)
            }
    }

    override fun onDestroy() {
        tones?.release()
        tones = null
        super.onDestroy()
    }
}
