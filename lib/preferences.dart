import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_android/shared_preferences_android.dart';

class Preferences {
  static Future<void>? _initFuture;
  static late SharedPreferencesWithCache instance;

  static const String id = 'id';
  static const String url = 'url';
  static const String webviewUrl = 'webview_url';
  static const String accuracy = 'accuracy';
  static const String distance = 'distance';
  static const String interval = 'interval';
  static const String angle = 'angle';
  static const String buffer = 'buffer';
  static const String wakelock = 'wakelock';
  static const String stopDetection = 'stop_detection';
  static const String password = 'password';

  static Future<void> init() async {
    _initFuture ??= _createInstance();
    await _initFuture;
  }

  static Future<void> _createInstance() async {
    instance = await SharedPreferencesWithCache.create(
      sharedPreferencesOptions: Platform.isAndroid
          ? SharedPreferencesAsyncAndroidOptions(backend: SharedPreferencesAndroidBackendLibrary.SharedPreferences)
          : SharedPreferencesOptions(),
      cacheOptions: SharedPreferencesWithCacheOptions(
        allowList: {
          id, url, webviewUrl, accuracy, distance, interval, angle, buffer, wakelock, stopDetection, password,
        },
      ),
    );
    if (instance.getString(id) == null) {
      await instance.setString(id, (Random().nextInt(90000000) + 10000000).toString());
      await instance.setString(url, 'http://demo.traccar.org:5055');
      await instance.setString(webviewUrl, 'http://localhost:8088/');
      await instance.setString(accuracy, 'medium');
      await instance.setInt(interval, 300);
      await instance.setInt(distance, 75);
      await instance.setBool(buffer, true);
      await instance.setBool(stopDetection, true);
    }
  }

  /// Returns a config map consumed by [NativeTracker] via MethodChannel.
  static Map<String, dynamic> buildConfig() {
    return {
      'serverUrl': instance.getString(url) ?? '',
      'deviceId': instance.getString(id) ?? '',
      'accuracy': instance.getString(accuracy) ?? 'medium',
      'intervalSeconds': instance.getInt(interval) ?? 300,
      'distanceMeters': instance.getInt(distance) ?? 75,
      'angleDegrees': instance.getInt(angle) ?? 0,
      'stopDetection': instance.getBool(stopDetection) ?? true,
      'wakeLock': instance.getBool(wakelock) ?? false,
      'buffer': instance.getBool(buffer) ?? true,
    };
  }
}

