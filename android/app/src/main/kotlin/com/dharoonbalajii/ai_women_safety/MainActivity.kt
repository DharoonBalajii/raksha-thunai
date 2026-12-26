package com.dharoonbalajii.ai_women_safety

import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /**
     * The app's code runs in the Flutter engine, which normally ends with its
     * screen. During an SOS it is kept, so swiping the app away doesn't stop
     * the SOS, and opening the app again returns to the same one.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        if (SosService.isRunning) keptEngine else null

    override fun shouldDestroyEngineWithHost(): Boolean = !SosService.isRunning

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        keptEngine = flutterEngine
        val app = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raksha_thunai/sos_service")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> result.success(SosService.start(app))
                        "stop" -> {
                            SosService.stop(app)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("sos_service", e.message, null)
                }
            }
        val hidden = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raksha_thunai/hidden_mode")
        HiddenMode.onRevealed = { hidden.invokeMethod("revealed", null) }
        // Left over from an SOS that was killed while the screen was hidden.
        if (!HiddenMode.isOn) Silence.end(app)
        hidden.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "show" -> result.success(HiddenMode.show(app, practice = call.arguments == true))
                    "hide" -> {
                        HiddenMode.hide(app)
                        result.success(null)
                    }
                    "access" -> result.success(
                        mapOf("cover" to HiddenMode.canCoverPhone(app), "silence" to Silence.isAllowed(app)),
                    )
                    "allowCover" -> {
                        app.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    "allowSilence" -> {
                        Silence.openSettings(app)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("hidden_mode", e.message, null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raksha_thunai/network_location")
            .setMethodCallHandler { call, result ->
                if (call.method == "get") NetworkLocation.request(app, result::success) else result.notImplemented()
            }
    }

    override fun onStart() {
        super.onStart()
        HiddenMode.activityShown(this)
    }

    /** Without the accessibility service, this is as far as it reaches. */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean = HiddenMode.isOn || super.dispatchKeyEvent(event)

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        @Suppress("DEPRECATION")
        if (!HiddenMode.isOn) super.onBackPressed()
    }

    override fun onDestroy() {
        // Read first: Flutter lets go of its engine in super.onDestroy().
        val engine = flutterEngine
        super.onDestroy()
        if (!SosService.isRunning && engine === keptEngine) keptEngine = null
    }

    private companion object {
        var keptEngine: FlutterEngine? = null
    }
}
