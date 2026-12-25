package app.bythefire.tv

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.Manifest
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import android.provider.Settings
import android.speech.RecognizerIntent
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var videoPlayers: VideoPlayers? = null
    private var device: MethodChannel? = null

    /** Set by a phone's player while it is shown: its small window's shape. */
    private var pipAspect: Rational? = null

    /** Home shrinks the player only while it plays. */
    private var pipPlaying = false

    /** The play / pause button of the small window. */
    private val pipButton = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            device?.invokeMethod("pipPlayPause", null)
        }
    }

    /** Waits for the words heard by [recognizeSpeech]. */
    private var speech: MethodChannel.Result? = null

    /**
     * The app is drawn over the video players' picture (VideoPlayers):
     * see-through where a player screen leaves it, opaque everywhere else.
     */
    override fun getTransparencyMode(): TransparencyMode = TransparencyMode.transparent

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        videoPlayers?.attach(findViewById(android.R.id.content))
        val filter = IntentFilter(PIP_PLAY_PAUSE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(pipButton, filter, RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(pipButton, filter)
        }
    }

    override fun onDestroy() {
        unregisterReceiver(pipButton)
        videoPlayers?.releaseAll()
        super.onDestroy()
    }

    /**
     * The small window's shape and play / pause button. Android 12 and
     * later: the system shrinks the player by itself on the Home gesture,
     * told beforehand; that gesture goes through the recent apps, too late
     * for [onUserLeaveHint].
     */
    private fun updatePip() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !canPip()) return
        val params = PictureInPictureParams.Builder()
        pipAspect?.let { params.setAspectRatio(it).setActions(listOf(playPauseAction())) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setAutoEnterEnabled(pipAspect != null && pipPlaying).setSeamlessResizeEnabled(true)
        }
        try {
            setPictureInPictureParams(params.build())
        } catch (_: IllegalStateException) {
            // Picture in picture turned off for the app in the system settings.
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun playPauseAction(): RemoteAction {
        val label = if (pipPlaying) "Pause" else "Lecture"
        val icon = if (pipPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val tap = PendingIntent.getBroadcast(
            this,
            0,
            Intent(PIP_PLAY_PAUSE).setPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return RemoteAction(Icon.createWithResource(this, icon), label, label, tap)
    }

    private fun canPip() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** Android 8 to 11: Home shrinks the player from here. */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        val aspect = pipAspect ?: return
        if (!pipPlaying || Build.VERSION.SDK_INT >= Build.VERSION_CODES.S || !canPip()) return
        try {
            enterPictureInPictureMode(
                PictureInPictureParams.Builder()
                    .setAspectRatio(aspect)
                    .setActions(listOf(playPauseAction()))
                    .build(),
            )
        } catch (_: IllegalStateException) {
            // Picture in picture turned off for the app in the system settings.
        }
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        device?.invokeMethod("pipChanged", inPip)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        videoPlayers = VideoPlayers(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.bythefire.tv/device")
            .also { device = it }
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTelevision" -> result.success(isTelevision())
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "installApk" -> result.success(installApk(call.argument<String>("path")!!))
                    "getBrightness" -> result.success(brightness())
                    "setBrightness" -> {
                        setBrightness(call.argument<Double>("value"))
                        result.success(null)
                    }
                    "saveDownload" -> result.success(
                        saveDownload(call.argument<String>("name")!!, call.argument<ByteArray>("bytes")!!),
                    )
                    "matchFrameRate" -> {
                        matchFrameRate(call.argument<Double>("fps") ?: 0.0)
                        result.success(null)
                    }
                    "setPip" -> {
                        pipAspect = pipAspect(call.argument<Int>("width"), call.argument<Int>("height"))
                        pipPlaying = call.argument<Boolean>("playing") == true
                        updatePip()
                        result.success(null)
                    }
                    "openInSmartTube" -> result.success(openInSmartTube(call.argument<String>("url")!!))
                    "onWifi" -> result.success(onWifi())
                    "freeSpace" -> result.success(freeSpace(call.argument<String>("path")!!))
                    "keepDownloading" -> {
                        keepDownloading(call.argument<String>("title"))
                        result.success(null)
                    }
                    "recognizeSpeech" -> recognizeSpeech(result)
                    "leavePlayback" -> {
                        leavePlayback()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun freeSpace(path: String): Long? = try {
        StatFs(path).availableBytes
    } catch (_: IllegalArgumentException) {
        null // Not a folder, or a card taken out.
    }

    private var askedToNotify = false

    /** [title] downloads, null when nothing does; asks once to notify it. */
    private fun keepDownloading(title: String?) {
        DownloadService.update(this, title)
        if (title == null || askedToNotify || isTelevision()) return
        askedToNotify = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFY_REQUEST)
        }
    }

    /** On Wi-Fi or cable, through a VPN too; false on mobile data or offline. */
    private fun onWifi(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.getNetworkCapabilities(manager.activeNetwork) ?: return false
        return network.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            network.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    /** Opens a YouTube link in SmartTube, beta or stable; false when neither is there. */
    private fun openInSmartTube(url: String): Boolean {
        for (app in listOf("com.liskovsoft.smarttubetv.beta", "com.liskovsoft.smarttubetv")) {
            try {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).setPackage(app))
                return true
            } catch (_: ActivityNotFoundException) {
                // Not installed: the next one.
            }
        }
        return false
    }

    /**
     * The system's speech recognition (the remote's microphone on a TV).
     * Gives what was heard, null when nothing was; an "unavailable" error
     * on a device without it.
     */
    private fun recognizeSpeech(result: MethodChannel.Result) {
        speech?.success(null)
        speech = null
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PROMPT, "Dis un titre")
        try {
            startActivityForResult(intent, SPEECH_REQUEST)
            speech = result
        } catch (_: ActivityNotFoundException) {
            result.error("unavailable", "No speech recognition", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SPEECH_REQUEST) return
        val heard = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        speech?.success(if (resultCode == RESULT_OK) heard else null)
        speech = null
    }

    private fun isTelevision(): Boolean {
        val uiMode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        return uiMode.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    /**
     * The video's shape, kept within what the system accepts (2.39:1 at
     * most either way); null turns picture in picture off. 16:9 when the
     * size is not known yet.
     */
    private fun pipAspect(width: Int?, height: Int?): Rational? {
        if (width == null || height == null || isTelevision()) return null
        if (width <= 0 || height <= 0) return Rational(16, 9)
        val ratio = (width.toDouble() / height).coerceIn(1 / 2.39, 2.39)
        return Rational((ratio * 1000).roundToInt(), 1000)
    }

    /** Brightness of this window, 0 to 1 (the system's when not set here). */
    private fun brightness(): Double {
        val own = window.attributes.screenBrightness
        if (own >= 0) return own.toDouble()
        return Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0
    }

    /**
     * Brightness of the player's window only (no permission needed: the
     * system setting is not changed). Null gives it back to the system.
     */
    private fun setBrightness(value: Double?) {
        val attributes = window.attributes
        attributes.screenBrightness = value?.toFloat()
            ?: android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        window.attributes = attributes
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(): android.view.Display =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display!! else windowManager.defaultDisplay

    /**
     * The screen's refresh rate follows the video: a mode of the same size
     * whose rate is a whole multiple of [fps] (50 Hz for 25 or 50 images a
     * second, 23.976 Hz for a film), the exact one first, then the highest.
     * None, or [fps] 0: the system's own mode. The TV may go dark a second
     * while it changes.
     */
    private fun matchFrameRate(fps: Double) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val display = currentDisplay()
        val current = display.mode
        val modeId = if (fps <= 0) 0 else display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .map { it to it.refreshRate / fps }
            .filter { (_, ratio) -> ratio.roundToInt() >= 1 && abs(ratio - ratio.roundToInt()) < 0.01 }
            .sortedWith(
                compareBy<Pair<android.view.Display.Mode, Double>> { (_, ratio) ->
                    (abs(ratio - ratio.roundToInt()) * 1000).roundToInt()
                }.thenByDescending { (mode, _) -> mode.refreshRate },
            )
            .firstOrNull()?.first?.modeId ?: 0
        val attributes = window.attributes
        if (attributes.preferredDisplayModeId == modeId) return
        attributes.preferredDisplayModeId = modeId
        window.attributes = attributes
    }

    /**
     * Out of the player, a slow rate (24 or 25 Hz) would make the menus
     * stutter: the system's mode comes back. 50 Hz stays, which spares the
     * TV going dark at each channel.
     */
    private fun leavePlayback() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        if (currentDisplay().mode.refreshRate < 40f) matchFrameRate(0.0)
    }

    /**
     * Opens the system installer on a downloaded update. Returns false when
     * the app may not install packages yet: the matching setting is opened
     * instead, and the user starts the update again once allowed.
     */
    private fun installApk(path: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                )
            } catch (_: ActivityNotFoundException) {
                // Some TVs have no such screen; the message tells what to do.
            }
            return false
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        return true
    }

    /**
     * Writes a file in the shared Downloads folder (Android 10 and later),
     * or in the app's own Downloads folder on older versions, which need no
     * storage permission. Returns where the file is, or null on failure.
     */
    private fun saveDownload(name: String, bytes: ByteArray): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "audio/x-mpegurl")
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return null
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) } ?: return null
            return "Téléchargements/$name"
        }
        val dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: return null
        val file = File(dir, name)
        file.writeBytes(bytes)
        return file.absolutePath
    }

    private companion object {
        const val SPEECH_REQUEST = 4701
        const val NOTIFY_REQUEST = 4703
        const val PIP_PLAY_PAUSE = "app.bythefire.tv.PIP_PLAY_PAUSE"
    }
}
