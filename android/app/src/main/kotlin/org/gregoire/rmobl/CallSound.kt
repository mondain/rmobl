package org.gregoire.rmobl

import android.app.Activity
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator

/** Rings through once before looking whether to play the ringtone again. */
private const val RING_CHECK_MILLIS = 1000L
private val VIBRATION = longArrayOf(0, 1000, 1000)

/**
 * The audio routing, ringing and proximity sensor of a call. All entry points
 * run on the main thread.
 */
class CallSound(private val activity: Activity) {
    private val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
    private val main = Handler(Looper.getMainLooper())
    private var proximity: PowerManager.WakeLock? = null
    private var focus: AudioFocusRequest? = null
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null
    private var ringBack: ToneGenerator? = null

    /** Whether playback belongs to a call. */
    var inCall = false
        private set
    private var speaker = false

    fun startCall() {
        inCall = true
        takeFocus()
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route()
    }

    fun setSpeaker(on: Boolean) {
        speaker = on
        if (inCall) route()
    }

    fun endCall() {
        speaker = false
        release()
        if (!inCall) return
        inCall = false
        dropFocus()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            audio.clearCommunicationDevice()
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = false
        }
        audio.mode = AudioManager.MODE_NORMAL
    }

    /** Pauses other apps' music for as long as the call. */
    private fun takeFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .build()
                .also { audio.requestAudioFocus(it) }
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(
                null,
                AudioManager.STREAM_VOICE_CALL,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
            )
        }
    }

    private fun dropFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let { audio.abandonAudioFocusRequest(it) }
            focus = null
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(null)
        }
    }

    /** Off the speaker, the system picks the earpiece or a connected headset. */
    private fun route() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val loud = audio.availableCommunicationDevices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            }
            if (speaker && loud != null) {
                audio.setCommunicationDevice(loud)
            } else {
                audio.clearCommunicationDevice()
            }
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = speaker
        }
        if (speaker) release() else acquire()
    }

    /** Turns the screen off while the phone is at the ear. */
    private fun acquire() {
        if (proximity != null ||
            !power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)
        ) {
            return
        }
        proximity = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "rmobl:call")
            .apply { acquire() }
    }

    private fun release() {
        proximity?.let { if (it.isHeld) it.release() }
        proximity = null
    }

    /** Rings and vibrates as the phone's ringer setting allows. */
    fun ring() {
        stopRinging()
        if (audio.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            ringtone = RingtoneManager.getRingtone(
                activity,
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
            )?.apply {
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
                play()
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) repeatRingtone()
        }
        if (audio.ringerMode != AudioManager.RINGER_MODE_SILENT) vibrate()
    }

    private fun repeatRingtone() {
        main.postDelayed({
            val ringing = ringtone ?: return@postDelayed
            if (!ringing.isPlaying) ringing.play()
            repeatRingtone()
        }, RING_CHECK_MILLIS)
    }

    @Suppress("DEPRECATION")
    private fun vibrate() {
        val found = activity.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            found.vibrate(VibrationEffect.createWaveform(VIBRATION, 0))
        } else {
            found.vibrate(VIBRATION, 0)
        }
        vibrator = found
    }

    /** What a caller hears while the other side rings. */
    fun ringBack() {
        stopRinging()
        ringBack = try {
            ToneGenerator(AudioManager.STREAM_VOICE_CALL, 80).apply {
                startTone(ToneGenerator.TONE_SUP_RINGTONE)
            }
        } catch (_: RuntimeException) {
            null
        }
    }

    fun stopRinging() {
        main.removeCallbacksAndMessages(null)
        ringtone?.stop()
        ringtone = null
        vibrator?.cancel()
        vibrator = null
        ringBack?.apply {
            stopTone()
            release()
        }
        ringBack = null
    }
}
