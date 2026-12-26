package com.dharoonbalajii.ai_women_safety

import android.accessibilityservice.AccessibilityService
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

/**
 * The person switches this on themselves in Android's accessibility
 * settings. It does something only while the screen is hidden during an SOS
 * (see [HiddenMode]): it holds the black cover, swallows the volume buttons
 * and closes the power menu. It cannot read what is on the screen.
 */
class CoverService : AccessibilityService() {
    override fun onServiceConnected() {
        running = this
        if (HiddenMode.isOn) HiddenMode.attach() else Silence.end(this)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (!HiddenMode.isOn || event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val window = "${event.packageName}/${event.className}"
        val fromSystem = event.packageName == "com.android.systemui" || event.packageName == "android"
        // Every maker names its power menu differently.
        if ((fromSystem && event.className?.contains("Dialog") == true) ||
            window.contains("globalactions", ignoreCase = true) ||
            window.contains("shutdown", ignoreCase = true)
        ) {
            performGlobalAction(GLOBAL_ACTION_BACK)
        }
    }

    override fun onKeyEvent(event: KeyEvent): Boolean = HiddenMode.isOn

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        running = null
        // Onto the app's own screen, if that is all there is now.
        HiddenMode.attach()
        return super.onUnbind(intent)
    }

    companion object {
        @Volatile
        var running: CoverService? = null
            private set
    }
}
