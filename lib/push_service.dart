import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:digital_track_client/password_service.dart';

import 'geolocation_service.dart';
import 'preferences.dart';

class PushService {
  static const _tokenRetryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 2),
  ];

  static Future<void> init() async {
    await FirebaseMessaging.instance.requestPermission();
    FirebaseMessaging.onBackgroundMessage(pushServiceBackgroundHandler);
    FirebaseMessaging.onMessage.listen(_onMessage);
    FirebaseMessaging.instance.onTokenRefresh.listen(_uploadToken);
    unawaited(_syncTokenWithRetry());
  }

  static Future<void> _syncTokenWithRetry() async {
    for (var attempt = 0; attempt <= _tokenRetryDelays.length; attempt++) {
      try {
        await _uploadToken(await FirebaseMessaging.instance.getToken());
        return;
      } catch (error) {
        if (attempt == _tokenRetryDelays.length) {
          developer.log('Failed to get notification token', error: error);
          return;
        }
        await Future<void>.delayed(_tokenRetryDelays[attempt]);
      }
    }
  }

  static Future<void> refreshToken() async {
    try {
      await _uploadToken(await FirebaseMessaging.instance.getToken());
    } catch (error) {
      developer.log('Failed to get notification token', error: error);
    }
  }

  static Future<void> _onMessage(RemoteMessage message) async {
    final command = message.data['command'];
    FirebaseCrashlytics.instance.log('push_command: $command');
    switch (command) {
      case 'positionSingle':
        await GeolocationService.tracker.requestPosition(Preferences.buildConfig());
      case 'positionPeriodic':
        await GeolocationService.tracker.start(Preferences.buildConfig());
      case 'positionStop':
        await GeolocationService.tracker.stop();
      case 'factoryReset':
        await PasswordService.setPassword('');
    }
  }

  static Future<void> _uploadToken(String? token) async {
    if (token == null) return;
    final id = Preferences.instance.getString(Preferences.id);
    final url = Preferences.instance.getString(Preferences.url);
    if (id == null || url == null) return;
    try {
      final request = await HttpClient().postUrl(Uri.parse(url));
      request.headers.contentType = ContentType.parse('application/x-www-form-urlencoded');
      request.write('id=${Uri.encodeComponent(id)}&notificationToken=${Uri.encodeComponent(token)}');
      await request.close();
    } catch (error) {
      developer.log('Failed to upload token', error: error);
    }
  }
}

@pragma('vm:entry-point')
Future<void> pushServiceBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await Preferences.init();
  FirebaseCrashlytics.instance.log('push_background_handler');
  await PushService._onMessage(message);
}
