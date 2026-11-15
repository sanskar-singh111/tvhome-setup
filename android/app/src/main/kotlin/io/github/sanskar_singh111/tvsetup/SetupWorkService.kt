package io.github.sanskar_singh111.tvsetup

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
 * Runs while setup, Put on TV or Undo everything is changing the TV: a foreground service with a quiet notification,
 * so Android keeps the app (and its Flutter engine, which outlives the activity) running in the background until the
 * work is done. It holds a partial wake lock for the same time, so the phone's CPU doesn't sleep in the middle of a
 * step; the lock has a time limit, so nothing is held for ever if the app is killed.
 *
 * Its type is connectedDevice (Android 14+): the work is talking to the TV on the home network. That type has no time
 * limit, and its prerequisite permission, CHANGE_WIFI_MULTICAST_STATE, is the one mDNS needs anyway.
 */
class SetupWorkService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Working on your TV"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: ""
        val n = notification(title, text)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTIFICATION_ID, n)
        }
        hold()
        // Not sticky: if Android ever kills the app anyway, the work is gone with it and the app says so at its next
        // start (unfinished-setup.json); a restarted service with nothing to guard would only confuse.
        return START_NOT_STICKY
    }

    private fun hold() {
        if (wake == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "tvsetup:work").apply {
                setReferenceCounted(false)
                acquire(LIMIT_MS)
            }
        }
        // No Wi-Fi lock: since Android 9 Wi-Fi stays connected while the phone sleeps, and taking a lock (either
        // mode) reconfigures the Wi-Fi chip; on the emulator that stalled the open connection to the TV for good.
    }

    private fun release() {
        wake?.let { if (it.isHeld) it.release() }
        wake = null
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    /** Swiping the app away from Recents leaves the work running; the engine isn't tied to the activity. */
    override fun onTaskRemoved(rootIntent: Intent?) {}

    private fun notification(title: String, text: String): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Changes on your TV", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while the app is changing your TV, so the change can finish"
                    setShowBadge(false)
                },
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        b.setSmallIcon(R.drawable.ic_stat_tv)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .setProgress(0, 0, true)
        if (Build.VERSION.SDK_INT >= 31) b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return b.build()
    }

    companion object {
        private const val CHANNEL = "tv-work"
        private const val NOTIFICATION_ID = 7
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"

        /** Twice the longest setup seen, so a stuck step can't keep the phone awake for ever. */
        private const val LIMIT_MS = 15 * 60 * 1000L

        fun start(context: Context, title: String, text: String) {
            val i = Intent(context, SetupWorkService::class.java).putExtra(EXTRA_TITLE, title).putExtra(EXTRA_TEXT, text)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SetupWorkService::class.java))
        }
    }
}
