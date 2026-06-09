package com.digitaltrack.mywebview

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.Location
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

class TrackingService : Service() {

    companion object {
        const val TAG = "TrackingService"

        const val ACTION_START = "ACTION_START"
        const val ACTION_STOP = "ACTION_STOP"
        const val ACTION_REQUEST_POSITION = "ACTION_REQUEST_POSITION"
        const val ACTION_TOGGLE = "ACTION_TOGGLE"

        const val EXTRA_SERVER_URL = "serverUrl"
        const val EXTRA_DEVICE_ID = "deviceId"
        const val EXTRA_INTERVAL_SECONDS = "intervalSeconds"
        const val EXTRA_DISTANCE_METERS = "distanceMeters"
        const val EXTRA_ACCURACY = "accuracy"

        private const val CHANNEL_ID = "TrackingServiceChannel"
        private const val NOTIFICATION_ID = 1

        @Volatile
        var isRunning = false
            private set
    }

    private lateinit var fusedLocationClient: FusedLocationProviderClient
    private var locationCallback: LocationCallback? = null

    private var serverUrl: String = ""
    private var deviceId: String = ""
    private var intervalSeconds: Int = 300
    private var distanceMeters: Int = 75
    private var accuracyMode: String = "medium"

    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()

    override fun onCreate() {
        super.onCreate()
        fusedLocationClient = LocationServices.getFusedLocationProviderClient(this)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                applyConfig(intent)
                startForeground(NOTIFICATION_ID, buildNotification("Tracking attivo"))
                isRunning = true
                startLocationUpdates()
            }
            ACTION_STOP -> {
                stopTracking()
            }
            ACTION_REQUEST_POSITION -> {
                applyConfig(intent)
                requestSinglePosition()
            }
            ACTION_TOGGLE -> {
                if (isRunning) stopTracking()
                else {
                    startForeground(NOTIFICATION_ID, buildNotification("Tracking attivo"))
                    isRunning = true
                    startLocationUpdates()
                }
            }
        }
        return START_STICKY
    }

    private fun applyConfig(intent: Intent) {
        intent.getStringExtra(EXTRA_SERVER_URL)?.takeIf { it.isNotEmpty() }?.let { serverUrl = it }
        intent.getStringExtra(EXTRA_DEVICE_ID)?.takeIf { it.isNotEmpty() }?.let { deviceId = it }
        intervalSeconds = intent.getIntExtra(EXTRA_INTERVAL_SECONDS, intervalSeconds)
        distanceMeters = intent.getIntExtra(EXTRA_DISTANCE_METERS, distanceMeters)
        accuracyMode = intent.getStringExtra(EXTRA_ACCURACY) ?: accuracyMode
    }

    private fun hasLocationPermission(): Boolean {
        val fine = ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION)
        return fine == PackageManager.PERMISSION_GRANTED || coarse == PackageManager.PERMISSION_GRANTED
    }

    private fun startLocationUpdates() {
        if (!hasLocationPermission()) {
            Log.w(TAG, "Location permission not granted")
            stopSelf()
            return
        }

        if (locationCallback != null) return

        val priority = when (accuracyMode) {
            "highest", "high" -> Priority.PRIORITY_HIGH_ACCURACY
            "low" -> Priority.PRIORITY_LOW_POWER
            else -> Priority.PRIORITY_BALANCED_POWER_ACCURACY
        }

        val intervalMs = (intervalSeconds * 1000).toLong()
        val request = LocationRequest.Builder(priority, intervalMs)
            .setMinUpdateDistanceMeters(distanceMeters.toFloat())
            .build()

        locationCallback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                result.lastLocation?.let { sendLocation(it) }
            }
        }

        try {
            fusedLocationClient.requestLocationUpdates(request, locationCallback!!, Looper.getMainLooper())
        } catch (e: SecurityException) {
            Log.e(TAG, "Cannot request location updates: ${e.message}")
        }
    }

    private fun requestSinglePosition() {
        if (!hasLocationPermission()) return
        try {
            fusedLocationClient.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null)
                .addOnSuccessListener { location -> location?.let { sendLocation(it) } }
        } catch (e: SecurityException) {
            Log.e(TAG, "Cannot get current location: ${e.message}")
        }
    }

    private fun stopTracking() {
        locationCallback?.let { fusedLocationClient.removeLocationUpdates(it) }
        locationCallback = null
        isRunning = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun getBatteryLevel(): Int {
        val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return -1
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        return if (level < 0 || scale <= 0) -1 else (level * 100 / scale)
    }

    private fun sendLocation(location: Location) {
        if (serverUrl.isEmpty() || deviceId.isEmpty()) {
            Log.w(TAG, "Server URL or device ID not set, skipping location send")
            return
        }

        val batt = getBatteryLevel()
        val timestamp = location.time / 1000L

        val sb = StringBuilder()
        sb.append("id=").append(URLEncoder.encode(deviceId, "UTF-8"))
        sb.append("&timestamp=").append(timestamp)
        sb.append("&lat=").append(String.format("%.6f", location.latitude))
        sb.append("&lon=").append(String.format("%.6f", location.longitude))
        sb.append("&speed=").append(String.format("%.1f", location.speed * 3.6f))
        sb.append("&bearing=").append(String.format("%.1f", location.bearing))
        sb.append("&altitude=").append(String.format("%.1f", location.altitude))
        sb.append("&accuracy=").append(String.format("%.1f", location.accuracy))
        if (batt >= 0) sb.append("&batt=").append(batt)

        val separator = if (serverUrl.contains("?")) "&" else "?"
        val url = "$serverUrl$separator$sb"

        Log.i(TAG, "Sending position: $url")

        val request = Request.Builder().url(url).build()
        httpClient.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                Log.e(TAG, "Send failed: ${e.message}")
                TrackingMethodChannel.addLog("FAIL ${e.message ?: "unknown error"}")
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    Log.i(TAG, "Position sent, status: ${it.code}")
                    TrackingMethodChannel.addLog("OK ${it.code} " +
                        "lat=${String.format("%.5f", location.latitude)} " +
                        "lon=${String.format("%.5f", location.longitude)}")
                }
            }
        })

        TrackingMethodChannel.addLog(
            "POS lat=${String.format("%.5f", location.latitude)} " +
            "lon=${String.format("%.5f", location.longitude)} " +
            "acc=${String.format("%.0f", location.accuracy)}m"
        )
    }

    private fun buildNotification(text: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val openPi = PendingIntent.getActivity(this, 0, openIntent, PendingIntent.FLAG_IMMUTABLE)

        val stopIntent = Intent(this, TrackingService::class.java).apply { action = ACTION_STOP }
        val stopPi = PendingIntent.getService(this, 1, stopIntent, PendingIntent.FLAG_IMMUTABLE)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("DigitalTrack")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentIntent(openPi)
            .addAction(R.drawable.ic_stat_notify, "Stop", stopPi)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "DigitalTrack Tracking",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Background location tracking service"
            }
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Restart service if killed by system while tracking
        if (isRunning) {
            val restartIntent = Intent(applicationContext, TrackingService::class.java)
            startService(restartIntent)
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        locationCallback?.let { fusedLocationClient.removeLocationUpdates(it) }
        isRunning = false
        super.onDestroy()
    }
}
