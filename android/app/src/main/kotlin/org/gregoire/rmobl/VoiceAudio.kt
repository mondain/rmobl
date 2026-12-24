package org.gregoire.rmobl

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.audiofx.AcousticEchoCanceler
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.LinkedBlockingQueue
import kotlin.concurrent.thread

private const val SAMPLE_RATE = 16000
private const val FRAME_SAMPLES = 320
private const val FRAME_BYTES = FRAME_SAMPLES * 2
private const val PERMISSION_REQUEST = 0x524d

/**
 * Microphone capture and speaker playback of mono 16-bit PCM at 16 kHz.
 *
 * Listening to the capture stream records and cancelling it stops. Capture and
 * playback both stop when the activity pauses. All entry points run on the main
 * thread.
 */
class VoiceAudio(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private class Capture(val record: AudioRecord, val sink: EventChannel.EventSink) {
        @Volatile var running = true
        var echo: AcousticEchoCanceler? = null
        lateinit var reader: Thread
    }

    private class Playback(val track: AudioTrack) {
        /** An empty array marks the end of the audio. */
        val queue = LinkedBlockingQueue<ByteArray>()
        @Volatile var aborted = false
        var finished: MethodChannel.Result? = null
        lateinit var writer: Thread
    }

    private val main = Handler(Looper.getMainLooper())
    private val sound = CallSound(activity)
    private val methods = MethodChannel(messenger, "org.gregoire.rmobl/audio")
    private val frames = EventChannel(messenger, "org.gregoire.rmobl/audio/capture")
    private var foreground = false
    private var capture: Capture? = null
    private var playback: Playback? = null
    private var permissionResult: MethodChannel.Result? = null

    init {
        methods.setMethodCallHandler(this)
        frames.setStreamHandler(this)
    }

    fun resume() {
        foreground = true
    }

    fun pause() {
        foreground = false
        capture?.sink?.endOfStream()
        stopCapture()
        stopPlayback()
        sound.stopRinging()
        sound.endCall()
    }

    fun dispose() {
        pause()
        methods.setMethodCallHandler(null)
        frames.setStreamHandler(null)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        permissionResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        permissionResult = null
    }

    private fun hasPermission() =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> result.success(hasPermission())
            "requestPermission" -> requestPermission(result)
            "playbackStart" -> startPlayback(result)
            "playbackWrite" -> {
                val frame = call.arguments as? ByteArray
                if (frame != null && frame.isNotEmpty()) playback?.queue?.add(frame)
                result.success(null)
            }
            "playbackFinish" -> finishPlayback(result)
            "playbackStop" -> {
                stopPlayback()
                result.success(null)
            }
            "callStart" -> done(result) { sound.startCall() }
            "callSpeaker" -> done(result) { sound.setSpeaker(call.arguments == true) }
            "callEnd" -> done(result) { sound.endCall() }
            "ringStart" -> done(result) { if (foreground) sound.ring() }
            "ringBackStart" -> done(result) { if (foreground) sound.ringBack() }
            "ringStop" -> done(result) { sound.stopRinging() }
            else -> result.notImplemented()
        }
    }

    private inline fun done(result: MethodChannel.Result, action: () -> Unit) {
        action()
        result.success(null)
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (hasPermission()) {
            result.success(true)
        } else if (permissionResult != null) {
            result.error("busy", "A permission request is already open", null)
        } else {
            permissionResult = result
            activity.requestPermissions(
                arrayOf(Manifest.permission.RECORD_AUDIO),
                PERMISSION_REQUEST,
            )
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stopCapture()
        if (!foreground) {
            events.error("background", "The app is not in the foreground", null)
            return
        }
        if (!hasPermission()) {
            events.error("permission", "Microphone permission is not granted", null)
            return
        }
        val record = createRecord()
        if (record == null) {
            events.error("microphone", "Could not start the microphone", null)
            return
        }
        val started = Capture(record, events)
        if (AcousticEchoCanceler.isAvailable()) {
            started.echo = AcousticEchoCanceler.create(record.audioSessionId)?.apply { enabled = true }
        }
        capture = started
        started.reader = thread(name = "rmobl-capture") { read(started) }
    }

    override fun onCancel(arguments: Any?) = stopCapture()

    @SuppressLint("MissingPermission") // onListen checks it.
    private fun createRecord(): AudioRecord? {
        val minimum = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minimum <= 0) return null
        var record: AudioRecord? = null
        return try {
            record = AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minimum, FRAME_BYTES * 4),
            )
            check(record.state == AudioRecord.STATE_INITIALIZED)
            record.startRecording()
            check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            record
        } catch (_: RuntimeException) {
            record?.release()
            null
        }
    }

    private fun read(source: Capture) {
        while (source.running) {
            val frame = ByteArray(FRAME_BYTES)
            var filled = 0
            while (source.running && filled < FRAME_BYTES) {
                val read = source.record.read(frame, filled, FRAME_BYTES - filled)
                if (read <= 0) {
                    main.post {
                        if (capture === source) {
                            source.sink.error("microphone", "Microphone read failed", null)
                            stopCapture()
                        }
                    }
                    return
                }
                filled += read
            }
            if (filled == FRAME_BYTES) {
                main.post { if (capture === source) source.sink.success(frame) }
            }
        }
    }

    private fun stopCapture() {
        val stopping = capture ?: return
        capture = null
        stopping.running = false
        // Stopping unblocks a pending read.
        runCatching { stopping.record.stop() }
        stopping.reader.join()
        stopping.echo?.release()
        stopping.record.release()
    }

    private fun startPlayback(result: MethodChannel.Result) {
        stopPlayback()
        if (!foreground) {
            result.error("background", "The app is not in the foreground", null)
            return
        }
        val track = createTrack()
        if (track == null) {
            result.error("speaker", "Could not start playback", null)
            return
        }
        val started = Playback(track)
        playback = started
        started.writer = thread(name = "rmobl-playback") { write(started) }
        result.success(null)
    }

    private fun createTrack(): AudioTrack? {
        var track: AudioTrack? = null
        return try {
            val minimum = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            check(minimum > 0)
            track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(
                            // Call audio follows the call's route and is cancelled
                            // from what the microphone hears.
                            if (sound.inCall) {
                                AudioAttributes.USAGE_VOICE_COMMUNICATION
                            } else {
                                AudioAttributes.USAGE_MEDIA
                            },
                        )
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build(),
                )
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(minimum, FRAME_BYTES * 4))
                .build()
            track.play()
            track
        } catch (_: RuntimeException) {
            track?.release()
            null
        }
    }

    private fun write(target: Playback) {
        var samples = 0
        try {
            while (!target.aborted) {
                val frame = target.queue.take()
                if (frame.isEmpty()) break
                val written = target.track.write(frame, 0, frame.size)
                if (written < 0) {
                    target.aborted = true
                } else {
                    samples += written / 2
                }
            }
            if (!target.aborted) drain(target, samples)
        } catch (_: InterruptedException) {
            // stopPlayback interrupts the wait.
        }
        main.post { completePlayback(target) }
    }

    /** Waits for the buffered audio to play, with a limit for stalled outputs. */
    private fun drain(target: Playback, samples: Int) {
        target.track.stop()
        val buffered = target.track.bufferSizeInFrames
        val deadline = SystemClock.elapsedRealtime() + buffered * 1000L / SAMPLE_RATE + 1000
        while (!target.aborted &&
            target.track.playbackHeadPosition < samples &&
            SystemClock.elapsedRealtime() < deadline
        ) {
            Thread.sleep(10)
        }
    }

    private fun finishPlayback(result: MethodChannel.Result) {
        val finishing = playback
        if (finishing == null || finishing.finished != null) {
            result.success(false)
            return
        }
        finishing.finished = result
        finishing.queue.add(ByteArray(0))
    }

    private fun completePlayback(target: Playback) {
        if (playback !== target) return
        playback = null
        target.track.release()
        target.finished?.success(!target.aborted)
    }

    private fun stopPlayback() {
        val stopping = playback ?: return
        playback = null
        stopping.aborted = true
        // Pausing unblocks a pending write.
        runCatching { stopping.track.pause() }
        stopping.writer.interrupt()
        stopping.writer.join()
        stopping.track.release()
        stopping.finished?.success(false)
    }
}
