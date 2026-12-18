package com.stridefree.stride_free

import android.media.AudioManager
import android.media.ToneGenerator
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var tones: ToneGenerator? = null
    private val coach by lazy { CoachPlayer(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stride_free/cue")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "beep" -> beep(call.arguments as Int)
                    "say" -> coach.say(
                        call.argument<List<String>>("ids") ?: emptyList(),
                        call.argument<Boolean>("now") == true,
                    )
                    "hush" -> coach.hush()
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            }
    }

    private fun beep(ms: Int) {
        try {
            val t = tones ?: ToneGenerator(AudioManager.STREAM_MUSIC, 90).also { tones = it }
            t.startTone(ToneGenerator.TONE_DTMF_S, ms)
        } catch (_: RuntimeException) {
            // no audio track left: the screen and the vibration still tell
        }
    }

    override fun onDestroy() {
        tones?.release()
        tones = null
        coach.hush()
        super.onDestroy()
    }
}
