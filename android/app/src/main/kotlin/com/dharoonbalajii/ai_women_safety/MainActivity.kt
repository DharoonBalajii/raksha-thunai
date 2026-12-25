package com.dharoonbalajii.ai_women_safety

import android.content.Context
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raksha_thunai/network_location")
            .setMethodCallHandler { call, result ->
                if (call.method == "get") NetworkLocation.request(app, result::success) else result.notImplemented()
            }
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
