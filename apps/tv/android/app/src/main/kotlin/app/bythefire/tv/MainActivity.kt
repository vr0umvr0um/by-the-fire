package app.bythefire.tv

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.bythefire.tv/device")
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
                    else -> result.notImplemented()
                }
            }
    }

    private fun isTelevision(): Boolean {
        val uiMode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        return uiMode.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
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
}
