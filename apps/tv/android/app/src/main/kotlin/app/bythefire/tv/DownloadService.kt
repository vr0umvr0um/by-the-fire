package app.bythefire.tv

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps the app going while it downloads, behind another app or with the
 * screen off. The download itself is made by the app: swiped away from the
 * recent apps, it stops, to be resumed later.
 */
class DownloadService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = notification(this, intent?.getStringExtra(TITLE).orEmpty())
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(ID, notification)
            }
        } catch (_: IllegalStateException) {
            // Not allowed now (in the background, or six hours used today).
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        if (wakeLock == null) {
            wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ByTheFire:download")
                .apply { acquire(MAX_MS) }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    /** Android 15 and later: six hours a day at most. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        running = false
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 4702
        private const val CHANNEL = "downloads"
        private const val TITLE = "title"
        private const val MAX_MS = 6 * 60 * 60 * 1000L
        private var running = false

        /** [title] downloads; null when nothing does any more. */
        fun update(context: Context, title: String?) {
            val intent = Intent(context, DownloadService::class.java)
            if (title == null) {
                running = false
                context.stopService(intent)
            } else if (running) {
                manager(context).notify(ID, notification(context, title))
            } else {
                try {
                    context.startService(intent.putExtra(TITLE, title))
                } catch (_: IllegalStateException) {
                    // The app is in the background: it goes on while it can.
                }
            }
        }

        private fun manager(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun notification(context: Context, title: String): Notification {
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager(context).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Téléchargements", NotificationManager.IMPORTANCE_LOW),
                )
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val open = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return builder
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Téléchargement en cours")
                .setContentText(title)
                .setContentIntent(open)
                .setOngoing(true)
                .build()
        }
    }
}
