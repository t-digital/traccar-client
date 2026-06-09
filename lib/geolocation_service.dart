import 'dart:io';

import 'package:flutter/services.dart';

import 'preferences.dart';

/// Log entry produced by the native tracking service.
class LogEntry {
  final int time;
  final String message;
  LogEntry({required this.time, required this.message});
}

/// Bridges Flutter to the native [TrackingService] via MethodChannel.
class NativeTracker {
  static const _channel = MethodChannel('com.digitaltrack.mywebview/tracking');

  Future<bool> start(Map<String, dynamic> config) async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('start', config) ?? false;
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('stop');
  }

  Future<bool> isTracking() async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('isTracking') ?? false;
  }

  Future<void> requestPosition(Map<String, dynamic> config) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('requestPosition', config);
  }

  Future<List<LogEntry>> getLogs() async {
    if (!Platform.isAndroid) return [];
    final raw = await _channel.invokeListMethod<Map>('getLogs') ?? [];
    return raw
        .map((e) => LogEntry(
              time: (e['time'] as num).toInt(),
              message: e['message'] as String? ?? '',
            ))
        .toList();
  }

  Future<void> clearLogs() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('clearLogs');
  }
}

class GeolocationService {
  static final tracker = NativeTracker();

  static Future<void> restartIfTracking() async {
    if (await tracker.isTracking()) {
      await tracker.stop();
      await tracker.start(Preferences.buildConfig());
    }
  }
}
