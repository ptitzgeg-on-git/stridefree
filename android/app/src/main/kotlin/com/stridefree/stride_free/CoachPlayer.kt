package com.stridefree.stride_free

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import io.flutter.FlutterInjector
import java.io.IOException

/** Plays the coach's recorded phrases one after the other, lowering the music meanwhile. */
class CoachPlayer(private val context: Context) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        .setAudioAttributes(attributes)
        .setOnAudioFocusChangeListener { if (it == AudioManager.AUDIOFOCUS_LOSS) hush() }
        .build()
    private val queue = ArrayDeque<String>()
    private var player: MediaPlayer? = null

    fun say(ids: List<String>, now: Boolean) {
        if (now) {
            queue.clear()
            stop()
        }
        queue.addAll(ids)
        if (player == null) next()
    }

    fun hush() {
        queue.clear()
        stop()
        audio.abandonAudioFocusRequest(focus)
    }

    private fun stop() {
        player?.release()
        player = null
    }

    private fun next() {
        stop()
        val id = queue.removeFirstOrNull()
        if (id == null) {
            audio.abandonAudioFocusRequest(focus)
            return
        }
        // Refused during a phone call: the coach keeps quiet.
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            queue.clear()
            return
        }
        val path = FlutterInjector.instance().flutterLoader()
            .getLookupKeyForAsset("assets/coach/$id.ogg")
        val p = MediaPlayer()
        player = p
        try {
            p.setAudioAttributes(attributes)
            context.assets.openFd(path).use { p.setDataSource(it) }
            p.setOnPreparedListener { it.start() }
            p.setOnCompletionListener { if (player === it) next() }
            p.setOnErrorListener { mp, _, _ ->
                if (player === mp) next()
                true
            }
            p.prepareAsync()
        } catch (_: IOException) {
            next()
        } catch (_: IllegalStateException) {
            next()
        }
    }
}
