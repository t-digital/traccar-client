import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'geolocation_service.dart';
import 'preferences.dart';

class DigitalTrackWebviewScreen extends StatefulWidget {
  const DigitalTrackWebviewScreen({super.key});

  @override
  State<DigitalTrackWebviewScreen> createState() => _DigitalTrackWebviewScreenState();
}

class _DigitalTrackWebviewScreenState extends State<DigitalTrackWebviewScreen> {
  late final WebViewController _controller;
  late String _currentUrl;
  bool _isLoading = true;
  Timer? _trackingSyncTimer;

  @override
  void initState() {
    super.initState();
    _currentUrl = _sanitizeUrl(
      Preferences.instance.getString(Preferences.webviewUrl),
      fallback: 'https://digital-track.com/',
    );

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() => _isLoading = true);
          },
          onPageFinished: (_) async {
            await _injectCompatibilityBridge();
            await _pushTrackingStateToWeb();
            if (!mounted) return;
            setState(() => _isLoading = false);
          },
        ),
      )
      ..addJavaScriptChannel(
        'DigitalTrackApp',
        onMessageReceived: (message) async {
          await _handleWebCommand(message.message);
        },
      )
      ..loadRequest(Uri.parse(_currentUrl));

    _trackingSyncTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      await _pushTrackingStateToWeb();
    });
  }

  @override
  void dispose() {
    _trackingSyncTimer?.cancel();
    super.dispose();
  }

  Future<void> _injectCompatibilityBridge() async {
    // Keep old Android bridge names available for legacy web scripts.
    const script = '''
      (function() {
        if (window.__digitalTrackBridgeReady) return;

        function postCommand(command, payload) {
          if (!window.DigitalTrackApp || !window.DigitalTrackApp.postMessage) return;
          var message = payload ? JSON.stringify({ command: command, payload: payload }) : command;
          window.DigitalTrackApp.postMessage(message);
        }

        window.Android = window.Android || {};
        window.Android.restoreNotification = function() { postCommand('restoreNotification'); };
        window.Android.updateTraccarSession = function() { postCommand('syncSession'); };
        window.Android.requestSinglePosition = function() { postCommand('requestPosition'); };
        window.Android.startTracking = function() { postCommand('startTracking'); };
        window.Android.stopTracking = function() { postCommand('stopTracking'); };

        window.DigitalTrackNotification = window.DigitalTrackNotification || {};
        window.DigitalTrackNotification.restoreNotification = function() { postCommand('restoreNotification'); };

        window.__digitalTrackBridgeReady = true;
      })();
    ''';

    await _controller.runJavaScript(script);
  }

  Future<void> _handleWebCommand(String rawMessage) async {
    var command = rawMessage;

    try {
      final decoded = jsonDecode(rawMessage);
      if (decoded is Map<String, dynamic>) {
        command = decoded['command']?.toString() ?? command;
      }
    } catch (_) {
      // Use plain-string command when payload is not JSON.
    }

    switch (command) {
      case 'startTracking':
        await GeolocationService.tracker.start(Preferences.buildConfig());
        await _pushTrackingStateToWeb();
        return;
      case 'stopTracking':
        await GeolocationService.tracker.stop();
        await _pushTrackingStateToWeb();
        return;
      case 'requestPosition':
        await GeolocationService.tracker.requestPosition(Preferences.buildConfig());
        return;
      case 'restoreNotification':
        // Traccar SDK manages persistent notifications itself; force refresh by restarting if active.
        await GeolocationService.restartIfTracking();
        return;
      case 'syncSession':
        // Session cookie sync is only relevant in native DigitalTrack Android app.
        // Ignore safely in Flutter integration.
        return;
      default:
        return;
    }
  }

  Future<void> _pushTrackingStateToWeb() async {
    final isTracking = await GeolocationService.tracker.isTracking();
    final escapedUrl = _escapeJsString(_currentUrl);

    final script = '''
      (function() {
        window.__digitalTrackNativeState = {
          trackingEnabled: ${isTracking ? 'true' : 'false'},
          configuredUrl: '$escapedUrl'
        };

        if (typeof window.onNativeTrackingState === 'function') {
          window.onNativeTrackingState(window.__digitalTrackNativeState);
        }
      })();
    ''';

    await _controller.runJavaScript(script);
  }

  String _escapeJsString(String input) {
    return input
        .replaceAll('\\', '\\\\')
        .replaceAll("'", "\\'")
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\r');
  }

  Future<void> _reloadWithLatestSettings() async {
    _currentUrl = _sanitizeUrl(
      Preferences.instance.getString(Preferences.webviewUrl),
      fallback: _currentUrl,
    );
    await _controller.loadRequest(Uri.parse(_currentUrl));
  }

  String _sanitizeUrl(String? raw, {required String fallback}) {
    if (raw == null || raw.trim().isEmpty) {
      return fallback;
    }

    final trimmed = raw.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme) {
      return trimmed;
    }

    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DigitalTrack WebView'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _controller.reload();
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings_backup_restore),
            onPressed: _reloadWithLatestSettings,
          ),
        ],
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}
