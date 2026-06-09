package com.digitaltrack.mywebview

import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentLinkedDeque

object TrackingMethodChannel {

    const val CHANNEL = "com.digitaltrack.mywebview/tracking"

    private val logs = ConcurrentLinkedDeque<Map<String, Any>>()
    private const val MAX_LOGS = 300

    fun addLog(message: String) {
        if (logs.size >= MAX_LOGS) logs.pollFirst()
        logs.addLast(mapOf("time" to System.currentTimeMillis(), "message" to message))
    }

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val config = call.arguments as? Map<*, *>
                val intent = buildIntent(context, TrackingService.ACTION_START, config)
                context.startForegroundService(intent)
                addLog("START deviceId=${config?.get("deviceId")} url=${config?.get("serverUrl")}")
                result.success(true)
            }

            "stop" -> {
                val intent = Intent(context, TrackingService::class.java).apply {
                    action = TrackingService.ACTION_STOP
                }
                context.startService(intent)
                addLog("STOP")
                result.success(null)
            }

            "isTracking" -> {
                result.success(TrackingService.isRunning)
            }

            "requestPosition" -> {
                val config = call.arguments as? Map<*, *>
                val intent = buildIntent(context, TrackingService.ACTION_REQUEST_POSITION, config)
                // One-shot position does not enter foreground mode in the service,
                // so it must not be started with startForegroundService.
                context.startService(intent)
                addLog("REQUEST_POSITION")
                result.success(null)
            }

            "getLogs" -> {
                result.success(logs.toList())
            }

            "clearLogs" -> {
                logs.clear()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun buildIntent(context: Context, action: String, config: Map<*, *>?): Intent {
        return Intent(context, TrackingService::class.java).apply {
            this.action = action
            putExtra(TrackingService.EXTRA_SERVER_URL, config?.get("serverUrl") as? String ?: "")
            putExtra(TrackingService.EXTRA_DEVICE_ID, config?.get("deviceId") as? String ?: "")
            putExtra(TrackingService.EXTRA_INTERVAL_SECONDS,
                (config?.get("intervalSeconds") as? Int) ?: 300)
            putExtra(TrackingService.EXTRA_DISTANCE_METERS,
                (config?.get("distanceMeters") as? Int) ?: 75)
            putExtra(TrackingService.EXTRA_ACCURACY,
                config?.get("accuracy") as? String ?: "medium")
        }
    }
}
