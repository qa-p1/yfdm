package io.github.qap1.yfdm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps yfdm alive while downloads run with the screen off or the app in the
 * background. The work itself happens in the app's engine; this only holds
 * the process in the foreground, keeps the processor awake and shows a quiet
 * notification with the progress and a Pause button.
 */
class DownloadService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_PAUSE) {
            onPause?.invoke()
            return START_NOT_STICKY
        }
        val waiting = intent?.getBooleanExtra(EXTRA_WAITING, false) ?: false
        val n = build(this, intent?.getStringExtra(EXTRA_TEXT) ?: "Downloading", intent?.getIntExtra(EXTRA_PERCENT, -1) ?: -1, waiting)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        // Waiting for Wi-Fi or a time of day needs no processor.
        if (waiting) letSleep() else stayAwake()
        return START_NOT_STICKY
    }

    private fun stayAwake() {
        if (wake?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "yfdm:downloads").apply { acquire(6 * 60 * 60 * 1000L) }
    }

    private fun letSleep() {
        wake?.let { if (it.isHeld) it.release() }
        wake = null
    }

    override fun onDestroy() {
        letSleep()
        super.onDestroy()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15 limits dataSync services to 6 hours a day.
        stopSelf()
    }

    companion object {
        private const val ID = 7301
        private const val CHANNEL = "downloads"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_PERCENT = "percent"
        private const val EXTRA_WAITING = "waiting"
        private const val ACTION_PAUSE = "io.github.qap1.yfdm.PAUSE"

        /** Set while the app is there to hear it. */
        var onPause: (() -> Unit)? = null

        fun update(context: Context, active: Int, text: String, percent: Int, waiting: Boolean) {
            val intent = Intent(context, DownloadService::class.java)
            if (active <= 0) {
                context.stopService(intent)
                return
            }
            intent.putExtra(EXTRA_TEXT, text).putExtra(EXTRA_PERCENT, percent).putExtra(EXTRA_WAITING, waiting)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
            } catch (_: Exception) {
                // Not allowed right now (e.g. started from the background); downloads still run while the app is open.
            }
        }

        private fun build(context: Context, text: String, percent: Int, waiting: Boolean): Notification {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, "Downloads in progress", NotificationManager.IMPORTANCE_LOW))
            }
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                flags,
            )
            val pause = PendingIntent.getService(
                context, 1,
                Intent(context, DownloadService::class.java).setAction(ACTION_PAUSE),
                flags,
            )
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(context, CHANNEL) else Notification.Builder(context)
            b.setSmallIcon(R.drawable.ic_stat_yfdm)
                .setColor(0xFF0B7A72.toInt())
                .setContentTitle(if (waiting) "Waiting" else "Downloading")
                .setContentText(text)
                .setContentIntent(open)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .addAction(Notification.Action.Builder(Icon.createWithResource(context, R.drawable.ic_stat_yfdm), "Pause", pause).build())
            if (!waiting) b.setProgress(100, percent.coerceAtLeast(0), percent < 0)
            return b.build()
        }
    }
}
