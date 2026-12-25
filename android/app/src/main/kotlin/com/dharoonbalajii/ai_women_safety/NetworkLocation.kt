package com.dharoonbalajii.ai_women_safety

import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper

/**
 * One position from Wi-Fi and mobile masts: rough, but quick, and it works
 * indoors, where GPS often finds nothing.
 *
 * Only for Android 11 and older. There, the location plugin listens to GPS
 * alone unless it goes through Google Play Services, which can put a dialog
 * over the SOS screen. From Android 12 on, the system combines both itself.
 */
object NetworkLocation {
    private const val GIVE_UP_AFTER_MS = 10_000L

    /** Calls [onResult] exactly once, with null if there is no position. */
    fun request(context: Context, onResult: (Map<String, Any>?) -> Unit) {
        val manager = context.getSystemService(LocationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ||
            !manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        ) {
            onResult(null)
            return
        }

        val main = Handler(Looper.getMainLooper())
        var done = false
        fun finish(location: Location?) {
            if (done) return
            done = true
            main.removeCallbacksAndMessages(null)
            onResult(
                location?.let {
                    mapOf("latitude" to it.latitude, "longitude" to it.longitude, "accuracy" to it.accuracy.toDouble())
                },
            )
        }

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) = finish(location)
            override fun onProviderDisabled(provider: String) = finish(null)
            override fun onProviderEnabled(provider: String) = Unit

            // Without this, Android 10 and older crash when they call it.
            @Deprecated("Never called from Android 10 on")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
        }
        main.postDelayed({
            manager.removeUpdates(listener)
            finish(null)
        }, GIVE_UP_AFTER_MS)
        try {
            @Suppress("DEPRECATION")
            manager.requestSingleUpdate(LocationManager.NETWORK_PROVIDER, listener, Looper.getMainLooper())
        } catch (e: SecurityException) {
            finish(null)
        }
    }
}
