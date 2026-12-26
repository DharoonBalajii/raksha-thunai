package com.dharoonbalajii.ai_women_safety

import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.lang.ref.WeakReference

/**
 * Makes the phone look switched off during an SOS: a black cover that takes
 * every touch, and no sound. The app goes on working underneath.
 *
 * With the accessibility service on, the cover lies over the whole phone.
 * Without it, only over this app.
 *
 * It must always be possible to get out, even if nothing hears the secret
 * word: two fingers held on the screen take the cover off.
 */
object HiddenMode {
    private const val TAG = "HiddenMode"
    private const val HOLD_MS = 5_000L
    private const val PRACTISED = "practised"

    @Volatile
    var isOn = false
        private set

    /** Told when it was ended by touch, not by the app. */
    var onRevealed: (() -> Unit)? = null

    private var activity = WeakReference<Activity>(null)
    private var cover: View? = null
    private var removeCover: (() -> Unit)? = null
    private var allowBack: (() -> Unit)? = null

    private fun store(context: Context) = context.getSharedPreferences("hidden_mode", Context.MODE_PRIVATE)

    fun canCoverPhone(context: Context): Boolean {
        if (CoverService.running != null) return true
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        val ours = ComponentName(context, CoverService::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == ours }
    }

    /**
     * False if there is nothing to put the cover on. [practice] is a try-out,
     * not an SOS.
     */
    fun show(context: Context, practice: Boolean): Boolean {
        if (isOn) return true
        if (practice && CoverService.running == null) store(context).edit().putBoolean(PRACTISED, true).apply()
        isOn = true
        attach()
        if (cover == null) {
            isOn = false
            return false
        }
        activity.get()?.let(::blockBack)
        Silence.start(context)
        return true
    }

    fun hide(context: Context) {
        isOn = false
        allowBack?.invoke()
        allowBack = null
        detach()
        Silence.end(context)
    }

    fun activityShown(shown: Activity) {
        activity = WeakReference(shown)
        if (!isOn) return
        blockBack(shown)
        // The screen was rebuilt underneath; the one with the cover is gone.
        if (CoverService.running == null) attach()
    }

    /**
     * Going back would leave the app, and with it the cover, if that is only
     * over the app. Before Android 13, MainActivity.onBackPressed does this.
     */
    private fun blockBack(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        allowBack?.invoke()
        val ignore = OnBackInvokedCallback { }
        val dispatcher = activity.onBackInvokedDispatcher
        dispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_OVERLAY, ignore)
        allowBack = { dispatcher.unregisterOnBackInvokedCallback(ignore) }
    }

    /** Puts the cover on the best place there is now. */
    fun attach() {
        if (!isOn) return
        detach()
        try {
            val service = CoverService.running
            if (service != null) coverPhone(service) else activity.get()?.let(::coverApp)
        } catch (e: Exception) {
            Log.w(TAG, "Could not cover the screen", e)
            detach()
        }
    }

    private fun detach() {
        try {
            removeCover?.invoke()
        } catch (e: Exception) {
            Log.w(TAG, "The cover was already gone", e)
        }
        removeCover = null
        cover = null
    }

    private fun coverPhone(service: CoverService) {
        val manager = service.getSystemService(WindowManager::class.java)
        val view = blackView(service)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
            PixelFormat.OPAQUE,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            title = "cover"
            screenBrightness = 0f
            buttonBrightness = 0f
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                fitInsetsTypes = 0
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        manager.addView(view, params)
        cover = view
        removeCover = { manager.removeViewImmediate(view) }
    }

    @Suppress("DEPRECATION")
    private fun coverApp(activity: Activity) {
        val window = activity.window
        val decor = window.decorView as ViewGroup
        val view = blackView(activity)
        val barsBefore = decor.systemUiVisibility
        val brightnessBefore = window.attributes.screenBrightness
        decor.addView(view, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        val flags = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        // The first time an app hides the navigation bar, Android puts a big
        // message on the screen. That must have happened while practising; in
        // an SOS, a small bar at the bottom gives away far less.
        val practised = store(activity).getBoolean(PRACTISED, false)
        decor.systemUiVisibility = if (practised) flags or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION else flags
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes = window.attributes.apply { screenBrightness = 0f }
        cover = view
        removeCover = {
            decor.removeView(view)
            decor.systemUiVisibility = barsBefore
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            window.attributes = window.attributes.apply { screenBrightness = brightnessBefore }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun blackView(context: Context) = View(context).apply {
        setBackgroundColor(Color.BLACK)
        val app = context.applicationContext
        val held = Runnable {
            hide(app)
            onRevealed?.invoke()
        }
        setOnTouchListener { view, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_POINTER_DOWN -> if (event.pointerCount == 2) view.postDelayed(held, HOLD_MS)
                MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> view.removeCallbacks(held)
            }
            true
        }
    }
}

/**
 * No ringing, no vibration, no sounds, and afterwards everything exactly as
 * it was. What it was is saved first, so that it can still be put back if the
 * app is killed in between.
 */
object Silence {
    private const val TAG = "Silence"
    private const val SAVED = "saved"
    private val streams = listOf(AudioManager.STREAM_MUSIC, AudioManager.STREAM_ALARM)

    private fun store(context: Context) = context.getSharedPreferences("silence", Context.MODE_PRIVATE)

    fun isAllowed(context: Context) =
        context.getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted

    fun start(context: Context) {
        val store = store(context)
        if (store.getBoolean(SAVED, false)) return
        val audio = context.getSystemService(AudioManager::class.java)
        val notifications = context.getSystemService(NotificationManager::class.java)
        store.edit().apply {
            putBoolean(SAVED, true)
            putInt("filter", notifications.currentInterruptionFilter)
            putInt("ringer", audio.ringerMode)
            for (stream in streams) putInt("volume$stream", audio.getStreamVolume(stream))
        }.commit()

        for (stream in streams) attempt { audio.setStreamVolume(stream, 0, 0) }
        if (isAllowed(context)) {
            // Total silence: calls, vibration and alarms too.
            attempt { notifications.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_NONE) }
        } else if (audio.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            // The most Android allows without that permission.
            attempt { audio.ringerMode = AudioManager.RINGER_MODE_VIBRATE }
        }
    }

    fun end(context: Context) {
        val store = store(context)
        if (!store.getBoolean(SAVED, false)) return
        val audio = context.getSystemService(AudioManager::class.java)
        val notifications = context.getSystemService(NotificationManager::class.java)
        val filter = store.getInt("filter", NotificationManager.INTERRUPTION_FILTER_ALL)
        if (isAllowed(context) && filter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN) {
            attempt { notifications.setInterruptionFilter(filter) }
        }
        val ringer = store.getInt("ringer", audio.ringerMode)
        if (audio.ringerMode != ringer) attempt { audio.ringerMode = ringer }
        for (stream in streams) attempt { audio.setStreamVolume(stream, store.getInt("volume$stream", 0), 0) }
        store.edit().clear().commit()
    }

    private fun attempt(change: () -> Unit) {
        try {
            change()
        } catch (e: SecurityException) {
            Log.w(TAG, "Not allowed by this phone", e)
        }
    }

    fun openSettings(context: Context) = context.startActivity(
        Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
    )
}
