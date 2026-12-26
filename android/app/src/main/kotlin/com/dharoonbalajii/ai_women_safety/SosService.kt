package com.dharoonbalajii.ai_women_safety

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * Runs for as long as an SOS is live. It does no work of its own: being a
 * foreground service is what lets the app go on using the microphone and
 * location with the dialer in front, the screen off, or the app swiped away.
 */
class SosService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            // Runs again when a permission is granted mid-SOS, to cover it too.
            show(typesAllowed(this))
            isRunning = true
        } catch (e: Exception) {
            // Android refuses if the app has just left the screen. If the
            // service was already running, it stays as it was.
            Log.w(TAG, "Could not run in the foreground", e)
            if (!isRunning) stopSelf()
        }
        if (isRunning && wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "raksha:sos")
                .apply { acquire(MAX_AWAKE_MS) }
        }
        // If Android kills the app, a bare service would come back without
        // the SOS. Opening the app picks the SOS up again instead.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        if (HiddenMode.isOn) {
            HiddenMode.hide(this)
            HiddenMode.onRevealed?.invoke()
        }
        wakeLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    private fun show(types: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification(), types)
        } else {
            startForeground(NOTIFICATION_ID, notification())
        }
    }

    /** Says nothing about an SOS: someone else may be looking at the phone. */
    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Running in the background", NotificationManager.IMPORTANCE_LOW),
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)
        return builder
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Raksha Thunai is running")
            .setContentText("Tap to open")
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val TAG = "SosService"
        private const val CHANNEL_ID = "running"
        private const val NOTIFICATION_ID = 1
        private const val MAX_AWAKE_MS = 12 * 60 * 60 * 1000L

        @Volatile
        var isRunning = false
            private set

        /** Android only allows types whose permission has been granted. */
        private fun typesAllowed(context: Context): Int {
            fun granted(permission: String) =
                context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

            var types = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                (granted(Manifest.permission.ACCESS_FINE_LOCATION) || granted(Manifest.permission.ACCESS_COARSE_LOCATION))
            ) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && granted(Manifest.permission.RECORD_AUDIO)) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            return types
        }

        /** False if there is nothing it could run for yet. */
        fun start(context: Context): Boolean {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && typesAllowed(context) == 0) return false
            // Plain startService, which is allowed while the app is on screen.
            // startForegroundService would crash the app if Android then
            // refused to let it into the foreground.
            context.startService(Intent(context, SosService::class.java))
            return true
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SosService::class.java))
        }
    }
}
