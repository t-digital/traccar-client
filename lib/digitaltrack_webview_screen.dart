import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'geolocation_service.dart';
import 'main_screen.dart';
import 'preferences.dart';

class DigitalTrackWebviewScreen extends StatefulWidget {
  const DigitalTrackWebviewScreen({super.key, this.showAppBar = true});

  final bool showAppBar;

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
            await _injectFlutterAppEntryButton();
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

  Future<void> _injectFlutterAppEntryButton() async {
    const script = '''
      (function() {
        if (window.__digitalTrackFlutterAppButtonReady) return;
        window.__digitalTrackFlutterApp = true;

        function findStrumentiElement() {
          var selectors = ['button', 'a', '[role="button"]', 'div', 'span'];
          for (var s = 0; s < selectors.length; s++) {
            var nodes = document.querySelectorAll(selectors[s]);
            for (var i = 0; i < nodes.length; i++) {
              var node = nodes[i];
              var text = (node.textContent || '').trim().toLowerCase();
              if (text === 'strumenti') {
                return node;
              }
            }
          }
          return null;
        }

        function insertButton() {
          if (document.getElementById('digitaltrack-traccar-client-btn')) {
            return true;
          }

          var strumenti = findStrumentiElement();
          if (!strumenti || !strumenti.parentNode) {
            return false;
          }

          var wrapper = document.createElement('div');
          wrapper.style.marginTop = '8px';
          wrapper.style.display = 'flex';
          wrapper.style.justifyContent = 'center';

          var btn = document.createElement('button');
          btn.id = 'digitaltrack-traccar-client-btn';
          btn.textContent = 'Traccar Client';
          btn.type = 'button';
          btn.style.padding = '10px 14px';
          btn.style.borderRadius = '8px';
          btn.style.border = '1px solid #c8c8c8';
          btn.style.background = '#ffffff';
          btn.style.cursor = 'pointer';
          btn.style.fontSize = '14px';

          btn.onclick = function(ev) {
            ev.preventDefault();
            if (window.DigitalTrackApp && window.DigitalTrackApp.postMessage) {
              window.DigitalTrackApp.postMessage('openTraccarClient');
            }
          };

          wrapper.appendChild(btn);
          strumenti.parentNode.insertBefore(wrapper, strumenti.nextSibling);
          return true;
        }

        if (insertButton()) {
          window.__digitalTrackFlutterAppButtonReady = true;
          return;
        }

        var attempts = 0;
        var interval = setInterval(function() {
          attempts += 1;
          if (insertButton() || attempts > 40) {
            if (document.getElementById('digitaltrack-traccar-client-btn')) {
              window.__digitalTrackFlutterAppButtonReady = true;
            }
            clearInterval(interval);
          }
        }, 250);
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
      case 'openTraccarClient':
        if (!mounted) {
          return;
        }
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const MainScreen()),
        );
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
    final appBar = widget.showAppBar
        ? AppBar(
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
          )
        : null;

    return Scaffold(
      appBar: appBar,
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
