package com.digitaltrack.mywebview

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var hardwareKeyChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TrackingMethodChannel.CHANNEL)
            .setMethodCallHandler { call, result ->
                TrackingMethodChannel.handle(this, call, result)
            }

        hardwareKeyChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.digitaltrack.mywebview/hardware_keys"
        )
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        return when (keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> {
                // Keep legacy behavior: VOLUME_DOWN dispatches '-' keydown to JS handlers.
                dispatchHardwareKeyToFlutter("-", 189)
                true
            }
            KeyEvent.KEYCODE_VOLUME_UP -> {
                // Keep legacy behavior: VOLUME_UP dispatches '+' keydown to JS handlers.
                dispatchHardwareKeyToFlutter("+", 187)
                true
            }
            else -> super.onKeyDown(keyCode, event)
        }
    }

    private fun dispatchHardwareKeyToFlutter(key: String, keyCode: Int) {
        hardwareKeyChannel?.invokeMethod(
            "onHardwareKey",
            mapOf(
                "key" to key,
                "keyCode" to keyCode
            )
        )
    }
}
