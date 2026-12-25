package app.bythefire.tv

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.KeyEvent
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.video.VideoFrameMetadataListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/**
 * Android's own video player (ExoPlayer) for the app's player screens.
 *
 * The picture is a SurfaceView behind the Flutter view, which is
 * see-through where the player screen draws nothing. The decoder's images
 * thus go straight to the screen, each one released for its own refresh:
 * no image shown twice then one skipped, as when they went through
 * Flutter.
 *
 * Several players may exist for a moment (one screen closing, another
 * opening): the last one created has the picture.
 */
@OptIn(UnstableApi::class)
class VideoPlayers(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private val players = LinkedHashMap<Int, Entry>()
    private var sink: EventChannel.EventSink? = null
    private var box: FrameLayout? = null
    private var surface: SurfaceView? = null
    private var shown: Entry? = null
    private val keys = MethodChannel(messenger, "app.bythefire.tv/keys")

    /**
     * Tells the system something plays here, so that the buttons of a
     * headset reach the player shown. The keys the app's window gets are
     * read by the player screens themselves.
     */
    private val session = MediaSession(activity, "ByTheFire").apply {
        setCallback(object : MediaSession.Callback() {
            override fun onMediaButtonEvent(button: Intent): Boolean {
                @Suppress("DEPRECATION")
                val event = button.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT) ?: return false
                val playing = shown?.player?.playWhenReady == true
                val key = when (event.keyCode) {
                    KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_HEADSETHOOK -> "playPause"
                    KeyEvent.KEYCODE_MEDIA_PLAY -> if (playing) null else "playPause"
                    KeyEvent.KEYCODE_MEDIA_PAUSE -> if (playing) "playPause" else null
                    KeyEvent.KEYCODE_MEDIA_NEXT -> "next"
                    KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "previous"
                    KeyEvent.KEYCODE_MEDIA_STOP -> "stop"
                    else -> return false
                }
                if (key != null && event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    keys.invokeMethod("mediaKey", key)
                }
                return true
            }
        })
    }

    init {
        MethodChannel(messenger, "app.bythefire.tv/exo").setMethodCallHandler(this)
        EventChannel(messenger, "app.bythefire.tv/exo/events").setStreamHandler(this)
    }

    /** Puts the picture's place behind the app's view, once at start. */
    fun attach(root: ViewGroup) {
        if (box != null) return
        val frame = FrameLayout(activity).apply {
            setBackgroundColor(Color.BLACK)
            visibility = View.GONE
        }
        val view = SurfaceView(activity)
        frame.addView(view, FrameLayout.LayoutParams(MATCH, MATCH, Gravity.CENTER))
        frame.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) fit()
        }
        root.addView(frame, 0, ViewGroup.LayoutParams(MATCH, MATCH))
        box = frame
        surface = view
        shown?.let { show(it) }
    }

    fun releaseAll() {
        for (entry in players.values.toList()) entry.release()
        players.clear()
        shown = null
        session.release()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Int>("id") ?: return result.error("id", "No player id", null)
        if (call.method == "create") {
            val entry = Entry(id)
            players[id] = entry
            show(entry)
            return result.success(null)
        }
        val entry = players[id] ?: return result.success(null)
        val player = entry.player
        if (call.method == "details") return result.success(entry.details())
        when (call.method) {
            "open" -> {
                val url = call.argument<String>("url")!!
                val start = (call.argument<Number>("start") ?: 0).toLong()
                entry.headers(call.argument<Map<String, String>>("headers") ?: emptyMap())
                entry.reset(url)
                player.setMediaItem(MediaItem.fromUri(url), start)
                player.prepare()
                player.playWhenReady = true
            }
            "play" -> {
                if (player.playbackState == Player.STATE_IDLE) player.prepare()
                player.play()
            }
            "pause" -> player.pause()
            "seek" -> player.seekTo((call.argument<Number>("position") ?: 0).toLong())
            "volume" -> player.volume = ((call.argument<Number>("volume") ?: 100).toFloat() / 100f).coerceIn(0f, 1f)
            "rate" -> player.setPlaybackSpeed((call.argument<Number>("rate") ?: 1).toFloat())
            "audioTrack" -> entry.select(C.TRACK_TYPE_AUDIO, call.argument<String>("track")!!)
            "subtitleTrack" -> entry.select(C.TRACK_TYPE_TEXT, call.argument<String>("track")!!)
            "dispose" -> {
                players.remove(id)
                entry.release()
                if (shown === entry) {
                    shown = null
                    players.values.lastOrNull()?.let { show(it) } ?: hide()
                }
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun show(entry: Entry) {
        val view = surface
        if (shown !== entry) shown?.player?.clearVideoSurfaceView(view)
        shown = entry
        if (view == null) return
        entry.player.setVideoSurfaceView(view)
        box?.visibility = View.VISIBLE
        fit()
        keepAwake()
    }

    private fun hide() {
        box?.visibility = View.GONE
        keepAwake()
    }

    /**
     * The screen stays on while something plays (ExoPlayer leaves that to
     * the app); paused, ended or failed, the device may sleep.
     */
    private fun keepAwake() {
        val player = shown?.player
        surface?.keepScreenOn = player != null && player.playWhenReady &&
            (player.playbackState == Player.STATE_BUFFERING || player.playbackState == Player.STATE_READY)
        updateSession()
    }

    private fun updateSession() {
        val player = shown?.player
        val state = when {
            player == null -> PlaybackState.STATE_NONE
            player.playWhenReady -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_STOP,
                )
                .setState(state, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f)
                .build(),
        )
        session.isActive = player != null
    }

    /** The picture as large as it goes in the screen, its shape kept. */
    private fun fit() {
        val frame = box ?: return
        val view = surface ?: return
        val entry = shown
        val w = frame.width
        val h = frame.height
        val params = if (entry == null || w == 0 || h == 0 || entry.width == 0 || entry.height == 0) {
            FrameLayout.LayoutParams(MATCH, MATCH, Gravity.CENTER)
        } else {
            val ratio = entry.width * entry.pixelRatio / entry.height
            var vw = w
            var vh = (w / ratio).roundToInt()
            if (vh > h) {
                vh = h
                vw = (h * ratio).roundToInt()
            }
            FrameLayout.LayoutParams(vw, vh, Gravity.CENTER)
        }
        val old = view.layoutParams as? FrameLayout.LayoutParams
        if (old == null || old.width != params.width || old.height != params.height) view.layoutParams = params
    }

    private fun send(entry: Entry, type: String, values: Map<String, Any?>) {
        sink?.success(mapOf("id" to entry.id, "type" to type) + values)
    }

    private inner class Entry(val id: Int) : Player.Listener, AnalyticsListener {
        val player: ExoPlayer
        private val http = DefaultHttpDataSource.Factory()
        var width = 0
        var height = 0
        var pixelRatio = 1f
        private var dropped = 0L
        private var fps = 0f
        private var lastPosition = -1L
        private var ticks = 0
        private var released = false
        private var url: String? = null
        private var triedHls = false

        // Images a second, from the images' own times when the stream does
        // not say it (live TS streams): the gaps between the first ones.
        // Written on the player's thread, read on the main one.
        @Volatile private var lastFrameUs = -1L
        private val gaps = ArrayList<Long>()
        private val frames = VideoFrameMetadataListener { presentationTimeUs, _, _, _ ->
            if (fps > 0f) return@VideoFrameMetadataListener
            val last = lastFrameUs
            lastFrameUs = presentationTimeUs
            if (last < 0) return@VideoFrameMetadataListener
            val gap = presentationTimeUs - last
            if (gap in 5_000..100_000) synchronized(gaps) { gaps += gap }
            if (synchronized(gaps) { gaps.size } >= 40) main.post { estimateFps() }
        }

        private val ticker = object : Runnable {
            override fun run() {
                if (released) return
                val position = player.currentPosition
                if (position != lastPosition) {
                    lastPosition = position
                    send(this@Entry, "position", mapOf("position" to position))
                }
                // Every 5 s while it plays: what the decoder did, to see
                // from `adb logcat -s btf-video` whether images are lost.
                if (++ticks % 20 == 0 && player.isPlaying) {
                    val counters = player.videoDecoderCounters
                    Log.i(
                        "btf-video",
                        "exo fps=$fps dropped=$dropped rendered=${counters?.renderedOutputBufferCount} " +
                            "skipped=${counters?.skippedOutputBufferCount} buffered=${player.totalBufferedDuration}ms " +
                            "decoder=${player.videoFormat?.sampleMimeType} ${player.videoFormat?.width}x${player.videoFormat?.height}",
                    )
                }
                main.postDelayed(this, 250)
            }
        }

        init {
            // The provider's address often moves from http to https.
            http
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(15_000)
                .setReadTimeoutMs(20_000)
            // The TV's own decoders first; FFmpeg for the sound they lack
            // (DTS, TrueHD…).
            val renderers = DefaultRenderersFactory(activity)
                .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
                .setEnableDecoderFallback(true)
            val load = DefaultLoadControl.Builder()
                .setBufferDurationsMs(20_000, 60_000, 1_500, 3_000)
                .build()
            player = ExoPlayer.Builder(activity, renderers)
                .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(activity, http)))
                .setLoadControl(load)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                        .build(),
                    true,
                )
                .setHandleAudioBecomingNoisy(true)
                .build()
            // Subtitles only come on by themselves when forced.
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .setIgnoredTextSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                .build()
            player.addListener(this)
            player.addAnalyticsListener(this)
            player.setVideoFrameMetadataListener(frames)
            main.post(ticker)
        }

        // User-Agent and Referer of the source, for the next loads. None:
        // ExoPlayer's own User-Agent.
        fun headers(headers: Map<String, String>) {
            http.setUserAgent(headers["User-Agent"])
            http.setDefaultRequestProperties(headers - "User-Agent")
        }

        fun reset(url: String) {
            this.url = url
            triedHls = false
            fps = 0f
            lastFrameUs = -1
            synchronized(gaps) { gaps.clear() }
            dropped = 0
            lastPosition = -1
        }

        fun release() {
            if (released) return
            released = true
            main.removeCallbacks(ticker)
            player.removeListener(this)
            player.removeAnalyticsListener(this)
            player.clearVideoFrameMetadataListener(frames)
            if (shown === this) player.clearVideoSurfaceView(surface)
            player.release()
        }

        /** What plays, for the options' « Flux » lines. */
        fun details(): Map<String, Any?> {
            val video = player.videoFormat
            val audio = player.audioFormat
            fun known(value: Int?) = value?.takeIf { it != Format.NO_VALUE }
            return mapOf(
                "video" to video?.sampleMimeType,
                "videoBitrate" to known(video?.bitrate),
                "fps" to fps.takeIf { it > 0f }?.toDouble(),
                "audio" to audio?.sampleMimeType,
                "channels" to known(audio?.channelCount),
                "audioBitrate" to known(audio?.bitrate),
            )
        }

        /** The usual rate nearest to the median gap between images. */
        private fun estimateFps() {
            if (fps > 0f || released) return
            val median = synchronized(gaps) {
                if (gaps.size < 40) return
                gaps.sorted()[gaps.size / 2].also { gaps.clear() }
            }
            val measured = 1_000_000.0 / median
            val usual = listOf(23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94, 60.0)
            val nearest = usual.minByOrNull { kotlin.math.abs(it - measured) } ?: return
            if (kotlin.math.abs(nearest - measured) > nearest * 0.02) return
            fps = nearest.toFloat()
            send(this, "fps", mapOf("fps" to nearest))
        }

        /** [id]: "auto", "no", or a track as [sendTracks] names it. */
        fun select(type: Int, id: String) {
            val builder = player.trackSelectionParameters.buildUpon()
            when (id) {
                "auto" -> builder.clearOverridesOfType(type).setTrackTypeDisabled(type, false)
                "no" -> builder.setTrackTypeDisabled(type, true)
                else -> {
                    val (g, t) = id.drop(1).split('.').map { it.toInt() }
                    val group = player.currentTracks.groups.getOrNull(g) ?: return
                    builder.setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, t))
                        .setTrackTypeDisabled(type, false)
                }
            }
            player.trackSelectionParameters = builder.build()
        }

        private fun sendState() {
            if (shown === this) keepAwake()
            val duration = player.duration
            send(
                this,
                "state",
                mapOf(
                    "playing" to player.playWhenReady,
                    "buffering" to (player.playbackState == Player.STATE_BUFFERING),
                    "completed" to (player.playbackState == Player.STATE_ENDED),
                    "duration" to if (duration == C.TIME_UNSET || player.isCurrentMediaItemLive) 0L else duration,
                    "rate" to player.playbackParameters.speed.toDouble(),
                    "volume" to player.volume * 100.0,
                ),
            )
        }

        private fun sendTracks(tracks: Tracks) {
            val audio = mutableListOf<Map<String, Any?>>()
            val text = mutableListOf<Map<String, Any?>>()
            var audioSelected: String? = null
            var textSelected: String? = null
            for ((g, group) in tracks.groups.withIndex()) {
                val audible = group.type == C.TRACK_TYPE_AUDIO
                if (!audible && group.type != C.TRACK_TYPE_TEXT) continue
                for (t in 0 until group.length) {
                    val format = group.getTrackFormat(t)
                    // Pictures of text (Blu-ray, DVB) cannot be drawn here.
                    if (!audible && format.sampleMimeType in imageSubtitles) continue
                    if (!group.isTrackSupported(t, true)) continue
                    val id = "${if (audible) 'a' else 's'}$g.$t"
                    val entry = mapOf(
                        "id" to id,
                        "title" to format.label,
                        "language" to format.language?.takeUnless { it == C.LANGUAGE_UNDETERMINED },
                    )
                    if (audible) audio += entry else text += entry
                    if (group.isTrackSelected(t)) {
                        if (audible) audioSelected = id else textSelected = id
                    }
                }
            }
            send(
                this,
                "tracks",
                mapOf(
                    "audio" to audio,
                    "subtitle" to text,
                    "audioSelected" to audioSelected,
                    "subtitleSelected" to textSelected,
                ),
            )
        }

        override fun onPlaybackStateChanged(playbackState: Int) = sendState()

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = sendState()

        override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) = sendState()

        override fun onVolumeChanged(volume: Float) = sendState()

        override fun onTimelineChanged(timeline: androidx.media3.common.Timeline, reason: Int) = sendState()

        override fun onTracksChanged(tracks: Tracks) = sendTracks(tracks)

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            width = videoSize.width
            height = videoSize.height
            pixelRatio = videoSize.pixelWidthHeightRatio
            if (shown === this) fit()
            send(this, "size", mapOf("width" to width, "height" to height))
        }

        override fun onCues(cueGroup: CueGroup) {
            send(this, "cues", mapOf("text" to cueGroup.cues.mapNotNull { it.text?.toString() }))
        }

        override fun onPlayerError(error: PlaybackException) {
            // A live HLS stream left too far behind: back to its live edge.
            if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) {
                player.seekToDefaultPosition()
                player.prepare()
                return
            }
            // An address without its kind (some M3U lists) that is a live
            // HLS stream: told so, once.
            val address = url
            if (error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED &&
                !triedHls && address != null
            ) {
                triedHls = true
                player.setMediaItem(
                    MediaItem.Builder().setUri(address).setMimeType(MimeTypes.APPLICATION_M3U8).build(),
                )
                player.prepare()
                return
            }
            send(this, "error", mapOf("message" to describe(error)))
        }

        override fun onVideoInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            if (format.frameRate > 0 && format.frameRate != fps) {
                fps = format.frameRate
                send(this, "fps", mapOf("fps" to fps.toDouble()))
            }
        }

        override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime, droppedFrames: Int, elapsedMs: Long) {
            dropped += droppedFrames
        }
    }

    /**
     * Words the app's messages look for (http code, network, format),
     * never the address: it may hold the credentials.
     */
    private fun describe(error: PlaybackException): String {
        val parts = mutableListOf(error.errorCodeName.lowercase())
        var cause: Throwable? = error.cause
        while (cause != null) {
            if (cause is HttpDataSource.InvalidResponseCodeException) {
                parts += "http ${cause.responseCode} ${cause.responseMessage ?: ""}".trim()
            }
            cause = cause.cause
        }
        if (error.errorCode in 3000..4999) parts += "format"
        return parts.joinToString(" ")
    }

    private companion object {
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        val imageSubtitles = setOf(MimeTypes.APPLICATION_PGS, MimeTypes.APPLICATION_DVBSUBS, MimeTypes.APPLICATION_VOBSUB)
    }
}
