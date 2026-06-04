import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'geolocation_service.dart';
import 'main_screen.dart';
import 'preferences.dart';

class DigitalTrackWebviewScreen extends StatefulWidget {
  const DigitalTrackWebviewScreen({super.key, this.showAppBar = true});

  final bool showAppBar;

  @override
  State<DigitalTrackWebviewScreen> createState() => _DigitalTrackWebviewScreenState();
}

class _DigitalTrackWebviewScreenState extends State<DigitalTrackWebviewScreen>
  with WidgetsBindingObserver {
  late final WebViewController _controller;
  late String _currentUrl;
  bool _isLoading = true;
  bool _hasLoadError = false;
  String _loadErrorMessage = '';
  Timer? _trackingSyncTimer;
  StreamSubscription<CompassEvent>? _nativeHeadingSubscription;
  double? _lastNativeHeadingDegrees;
  bool _nativeOrientationBridgeReady = false;
  bool _isSyncingSessionId = false;
  double? _lastNativeHeadingSentDegrees;
  int _lastNativeHeadingSentAtMs = 0;

  static const int _nativeHeadingMinIntervalMs = 250;
  static const double _nativeHeadingMinDeltaDegrees = 0.3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentUrl = _sanitizeUrl(
      Preferences.instance.getString(Preferences.webviewUrl),
      fallback: 'http://localhost:8088/',
    );

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _isLoading = true;
            });
          },
          onPageFinished: (_) async {
            await _injectCompatibilityBridge();
            await _injectNativeOrientationBridge();
            await _injectSensorDiagnosticsBridge();
            await _injectFlutterAppEntryButton();
            await _pushLatestNativeHeadingToWeb();
            await _syncDeviceIdFromWebSession();
            await _pushTrackingStateToWeb();
            if (!mounted) return;
            setState(() {
              _isLoading = false;
            });
          },
          onWebResourceError: (error) {
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _hasLoadError = true;
              _loadErrorMessage = _buildFriendlyErrorMessage(error.description);
            });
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

    _configurePlatformSpecificWebView();
    _ensureLocationPermissionForWebView();
    _startNativeHeadingBridge();

    _trackingSyncTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      await _pushTrackingStateToWeb();
      await _syncDeviceIdFromWebSession();
    });
  }

  Future<void> _configurePlatformSpecificWebView() async {
    if (!Platform.isAndroid) {
      return;
    }

    final platformController = _controller.platform;
    if (platformController is! AndroidWebViewController) {
      return;
    }

    await AndroidWebViewController.enableDebugging(true);
    await platformController.setGeolocationPermissionsPromptCallbacks(
      onShowPrompt: (request) async {
        final status = await Permission.locationWhenInUse.status;
        if (!status.isGranted) {
          final requested = await Permission.locationWhenInUse.request();
          if (!requested.isGranted) {
            return const GeolocationPermissionsResponse(allow: false, retain: false);
          }
        }
        return const GeolocationPermissionsResponse(allow: true, retain: true);
      },
    );
  }

  Future<void> _ensureLocationPermissionForWebView() async {
    final status = await Permission.locationWhenInUse.status;
    if (status.isGranted) {
      return;
    }
    await Permission.locationWhenInUse.request();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _trackingSyncTimer?.cancel();
    _nativeHeadingSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncConfiguredWebviewUrl());
    }
  }

  Future<void> _syncConfiguredWebviewUrl() async {
    final configuredUrl = _sanitizeUrl(
      Preferences.instance.getString(Preferences.webviewUrl),
      fallback: _currentUrl,
    );

    if (configuredUrl == _currentUrl) {
      return;
    }

    _currentUrl = configuredUrl;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _hasLoadError = false;
      });
    }

    await _controller.loadRequest(Uri.parse(_currentUrl));
  }

  Future<void> _syncDeviceIdFromWebSession() async {
    if (_isSyncingSessionId) {
      return;
    }

    _isSyncingSessionId = true;
    try {
      const script = '''
        (function() {
          console.log('[DT_SESSION_SYNC_JS] Searching for user code...');

          function getCookie(name) {
            var cookies = (document.cookie || '').split(';');
            for (var i = 0; i < cookies.length; i++) {
              var entry = cookies[i].trim();
              if (!entry) {
                continue;
              }
              var separator = entry.indexOf('=');
              var key = separator >= 0 ? entry.substring(0, separator).trim() : entry;
              if (key !== name) {
                continue;
              }
              var value = separator >= 0 ? entry.substring(separator + 1) : '';
              try {
                return decodeURIComponent(value);
              } catch (_) {
                return value;
              }
            }
            return '';
          }

          var cookieValue = getCookie('reg-user');
          console.log('[DT_SESSION_SYNC_JS] From cookie "reg-user": ' + cookieValue);
          if (cookieValue) {
            return cookieValue;
          }

          try {
            var allLocalStorageKeys = [];
            for (var i = 0; i < localStorage.length; i++) {
              allLocalStorageKeys.push(localStorage.key(i));
            }
            console.log('[DT_SESSION_SYNC_JS] localStorage keys: ' + JSON.stringify(allLocalStorageKeys));

            var fromLocalStorage = localStorage.getItem('reg-user-codice') || localStorage.getItem('reg-user') || '';
            console.log('[DT_SESSION_SYNC_JS] From localStorage key: ' + fromLocalStorage);
            if (fromLocalStorage) {
              return fromLocalStorage;
            }
          } catch (_) {
            console.log('[DT_SESSION_SYNC_JS] localStorage access failed');
          }

          try {
            var allSessionStorageKeys = [];
            for (var i = 0; i < sessionStorage.length; i++) {
              allSessionStorageKeys.push(sessionStorage.key(i));
            }
            console.log('[DT_SESSION_SYNC_JS] sessionStorage keys: ' + JSON.stringify(allSessionStorageKeys));

            var fromSessionStorage = sessionStorage.getItem('reg-user-codice') || sessionStorage.getItem('reg-user') || '';
            console.log('[DT_SESSION_SYNC_JS] From sessionStorage key: ' + fromSessionStorage);
            if (fromSessionStorage) {
              return fromSessionStorage;
            }
          } catch (_) {
            console.log('[DT_SESSION_SYNC_JS] sessionStorage access failed');
          }

          try {
            var xhr = new XMLHttpRequest();
            xhr.open('POST', '/rest/gui/session-code', false);
            xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
            xhr.send('');

            console.log('[DT_SESSION_SYNC_JS] session-code status: ' + xhr.status);
            if (xhr.status >= 200 && xhr.status < 300) {
              var payload = xhr.responseText || '';
              console.log('[DT_SESSION_SYNC_JS] session-code payload: ' + payload);
              if (payload) {
                try {
                  var parsed = JSON.parse(payload);
                  if (parsed && parsed.success && parsed.code) {
                    return parsed.code;
                  }
                } catch (_) {
                  // Ignore parse errors and continue.
                }
              }
            }
          } catch (_) {
            console.log('[DT_SESSION_SYNC_JS] session-code request failed');
          }

          console.log('[DT_SESSION_SYNC_JS] user code NOT FOUND');
          return '';
        })();
      ''';

      final result = await _controller.runJavaScriptReturningResult(script);
      final regUserCode = _extractRegUserCode(_extractJsString(result));
      print('[DT_SESSION_SYNC] Extracted reg-user code: "$regUserCode"');
      if (regUserCode.isEmpty) {
        print('[DT_SESSION_SYNC] Code is empty, skipping sync');
        return;
      }

      final currentId = (Preferences.instance.getString(Preferences.id) ?? '').trim();
      print('[DT_SESSION_SYNC] Current device ID: "$currentId"');
      print('[DT_SESSION_SYNC] Match: ${currentId == regUserCode}');
      if (currentId == regUserCode) {
        print('[DT_SESSION_SYNC] IDs match, no update needed');
        return;
      }

      print('[DT_SESSION_SYNC] Updating device ID from "$currentId" to "$regUserCode"');
      await Preferences.instance.setString(Preferences.id, regUserCode);
      print('[DT_SESSION_SYNC] Device ID saved');
      await GeolocationService.restartIfTracking();
      print('[DT_SESSION_SYNC] Tracking restarted if was active');
    } catch (_) {
      // Ignore transient script errors while navigating.
    } finally {
      _isSyncingSessionId = false;
    }
  }

  String _extractJsString(Object? value) {
    if (value == null) {
      return '';
    }

    String text = value.toString().trim();
    if (text.isEmpty || text == 'null' || text == 'undefined') {
      return '';
    }

    try {
      final decoded = jsonDecode(text);
      if (decoded is String) {
        return decoded;
      }
    } catch (_) {
      // Keep original text when it is not a JSON-encoded string.
    }

    return text;
  }

  String _extractRegUserCode(String rawValue) {
    final text = rawValue.trim();
    if (text.isEmpty) {
      return '';
    }

    dynamic decoded = text;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      // Keep plain text when not JSON.
    }

    if (decoded is String) {
      final normalized = decoded.trim();
      if (normalized.isNotEmpty) {
        return normalized;
      }
    }

    if (decoded is Map) {
      final keyCandidates = <String>[
        'code',
        'codice',
        'regUser',
        'reg_user',
        'userCode',
        'user_code',
        'id',
        'identifier',
        'deviceId',
      ];

      for (final key in keyCandidates) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) {
          return value.trim();
        }
        if (value is num) {
          return value.toString();
        }
      }
    }

    // Fallback: use plain text only when it is not a JSON object/array representation.
    if (!(text.startsWith('{') && text.endsWith('}')) && !(text.startsWith('[') && text.endsWith(']'))) {
      return text;
    }

    return '';
  }

  void _startNativeHeadingBridge() {
    _nativeHeadingSubscription?.cancel();
    _nativeHeadingSubscription = FlutterCompass.events?.listen((event) {
      final heading = event.heading;
      if (heading == null || heading.isNaN || heading.isInfinite) {
        return;
      }

      final normalizedHeading = ((heading % 360.0) + 360.0) % 360.0;
      _lastNativeHeadingDegrees = normalizedHeading;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final previousHeading = _lastNativeHeadingSentDegrees;
      final delta = previousHeading == null ? 360.0 : _angularDistanceDegrees(normalizedHeading, previousHeading);
      final elapsedMs = nowMs - _lastNativeHeadingSentAtMs;

      if (elapsedMs < _nativeHeadingMinIntervalMs && delta < _nativeHeadingMinDeltaDegrees) {
        return;
      }

      _lastNativeHeadingSentAtMs = nowMs;
      _lastNativeHeadingSentDegrees = normalizedHeading;
      unawaited(_pushNativeHeadingToWeb(normalizedHeading));
    });
  }

  double _angularDistanceDegrees(double a, double b) {
    final diff = (a - b).abs() % 360.0;
    return diff > 180.0 ? 360.0 - diff : diff;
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

  Future<void> _injectSensorDiagnosticsBridge() async {
    const script = '''
      (function() {
        if (window.__dtSensorDiagnosticsInstalled) {
          return;
        }

        window.__dtSensorDiagnosticsInstalled = true;
        window.__dtSensorDiagnosticsRehookCount = 0;
        window.__dtSensorLastOrientationLogTs = 0;
        window.__dtSensorLastOrientationSource = null;
        window.__dtSensorLastOrientationBearing = null;
        window.__dtSensorVerbose = false;

        function logSensor(type, payload) {
          if (!window.__dtSensorVerbose && type !== 'bridge') {
            return;
          }
          try {
            var text = '';
            try {
              text = JSON.stringify(payload || {});
            } catch (_) {
              text = String(payload || {});
            }
            console.log('[DT_SENSOR][' + type + '] ' + text);
          } catch (_) {}
        }

        function maybeLogOrientation(type, payload, throttleMs) {
          var now = Date.now();

          if (type === 'orientation' && payload) {
            var source = (payload.source || '').toString();
            var bearing = Number(payload.targetBearingDegrees);
            var lastSource = window.__dtSensorLastOrientationSource;
            var lastBearing = Number(window.__dtSensorLastOrientationBearing);
            var hasLastBearing = Number.isFinite(lastBearing);
            var hasBearing = Number.isFinite(bearing);

            if (hasBearing && hasLastBearing && source === lastSource) {
              var diff = Math.abs(bearing - lastBearing) % 360;
              if (diff > 180) {
                diff = 360 - diff;
              }

              // Skip near-identical orientation samples when arriving too frequently.
              if (diff < 0.2 && now - (window.__dtSensorLastOrientationLogTs || 0) < 900) {
                return;
              }
            }

            if (hasBearing) {
              window.__dtSensorLastOrientationBearing = bearing;
            }
            window.__dtSensorLastOrientationSource = source;
          }

          if (now - (window.__dtSensorLastOrientationLogTs || 0) < (throttleMs || 0)) {
            return;
          }
          window.__dtSensorLastOrientationLogTs = now;
          logSensor(type, payload || {});
        }

        function wrapGeolocation() {
          try {
            if (!navigator || !navigator.geolocation) {
              return;
            }

            var geo = navigator.geolocation;

            if (typeof geo.watchPosition === 'function' && !geo.watchPosition.__dtWrapped) {
              var originalWatchPosition = geo.watchPosition.bind(geo);
              var wrappedWatchPosition = function(success, error, options) {
                var wrappedSuccess = function(position) {
                  try {
                    var heading = Number(position && position.coords ? position.coords.heading : NaN);
                    var headingValid = Number.isFinite(heading) && heading >= 0;
                    logSensor('position', {
                      source: 'webview-geolocation-watch',
                      latitude: position && position.coords ? position.coords.latitude : null,
                      longitude: position && position.coords ? position.coords.longitude : null,
                      accuracyMeters: position && position.coords ? position.coords.accuracy : null,
                      bearingDegrees: headingValid ? heading : null,
                      bearingSource: headingValid ? 'gps-heading-sensor' : 'unknown-or-derived'
                    });
                  } catch (_) {}

                  if (typeof success === 'function') {
                    return success(position);
                  }
                };

                return originalWatchPosition(wrappedSuccess, error, options);
              };

              wrappedWatchPosition.__dtWrapped = true;
              geo.watchPosition = wrappedWatchPosition;
            }

            if (typeof geo.getCurrentPosition === 'function' && !geo.getCurrentPosition.__dtWrapped) {
              var originalGetCurrentPosition = geo.getCurrentPosition.bind(geo);
              var wrappedGetCurrentPosition = function(success, error, options) {
                var wrappedSuccess = function(position) {
                  try {
                    var heading = Number(position && position.coords ? position.coords.heading : NaN);
                    var headingValid = Number.isFinite(heading) && heading >= 0;
                    logSensor('position', {
                      source: 'webview-geolocation-once',
                      latitude: position && position.coords ? position.coords.latitude : null,
                      longitude: position && position.coords ? position.coords.longitude : null,
                      accuracyMeters: position && position.coords ? position.coords.accuracy : null,
                      bearingDegrees: headingValid ? heading : null,
                      bearingSource: headingValid ? 'gps-heading-sensor' : 'unknown-or-derived'
                    });
                  } catch (_) {}

                  if (typeof success === 'function') {
                    return success(position);
                  }
                };

                return originalGetCurrentPosition(wrappedSuccess, error, options);
              };

              wrappedGetCurrentPosition.__dtWrapped = true;
              geo.getCurrentPosition = wrappedGetCurrentPosition;
            }
          } catch (_) {}
        }

        function wrapOrientation() {
          try {
            if (typeof window.updateMapOrientation !== 'function') {
              return;
            }

            if (window.updateMapOrientation.__dtWrapped) {
              return;
            }

            var originalUpdateMapOrientation = window.updateMapOrientation;
            var wrappedUpdateMapOrientation = function(targetDegrees, source) {
              // Intentionally suppress high-frequency orientation logs to reduce noise.
              return originalUpdateMapOrientation.apply(this, arguments);
            };

            wrappedUpdateMapOrientation.__dtWrapped = true;
            window.updateMapOrientation = wrappedUpdateMapOrientation;
          } catch (_) {}
        }

        function bindDeviceOrientationEvents() {
          try {
            if (window.__dtDeviceOrientationBound) {
              return;
            }

            var handler = function(ev) {
              var hasCompassHeading = Number.isFinite(Number(ev && ev.webkitCompassHeading));
              var heading = hasCompassHeading ? Number(ev.webkitCompassHeading) : Number(ev && ev.alpha);

              maybeLogOrientation('orientation-raw', {
                source: hasCompassHeading ? 'deviceorientation-webkitCompassHeading' : 'deviceorientation-alpha',
                alpha: Number.isFinite(Number(ev && ev.alpha)) ? Number(ev.alpha) : null,
                beta: Number.isFinite(Number(ev && ev.beta)) ? Number(ev.beta) : null,
                gamma: Number.isFinite(Number(ev && ev.gamma)) ? Number(ev.gamma) : null,
                absolute: !!(ev && ev.absolute),
                compassHeading: hasCompassHeading ? Number(ev.webkitCompassHeading) : null,
                bearingDegrees: Number.isFinite(heading) ? heading : null
              }, 800);
            };

            window.addEventListener('deviceorientation', handler, { passive: true });
            window.addEventListener('deviceorientationabsolute', handler, { passive: true });
            window.__dtDeviceOrientationBound = true;
          } catch (_) {}
        }

        function wrapCandidateOrientationFunctions() {
          try {
            var names = [
              'updateMapOrientation',
              'updateCompassDirection',
              'setMapBearing',
              'setCompassRotation',
              'updateCoordinateCompass'
            ];

            for (var i = 0; i < names.length; i++) {
              var fnName = names[i];
              var fn = window[fnName];
              if (typeof fn !== 'function' || fn.__dtWrapped) {
                continue;
              }

              var wrapped = function(name, originalFn) {
                return function() {
                  var args = Array.prototype.slice.call(arguments);
                  maybeLogOrientation('orientation-fn', {
                    functionName: name,
                    args: args
                  }, 0);
                  return originalFn.apply(this, arguments);
                };
              }(fnName, fn);

              wrapped.__dtWrapped = true;
              window[fnName] = wrapped;
            }
          } catch (_) {}
        }

        logSensor('bridge', {
          status: 'installed',
          href: (window && window.location) ? window.location.href : 'unknown'
        });

        wrapGeolocation();
        wrapOrientation();
        bindDeviceOrientationEvents();
        wrapCandidateOrientationFunctions();

        // Page scripts may replace methods later; re-apply hooks for the first seconds.
        var rehookTimer = setInterval(function() {
          window.__dtSensorDiagnosticsRehookCount += 1;
          wrapGeolocation();
          wrapOrientation();
          bindDeviceOrientationEvents();
          wrapCandidateOrientationFunctions();

          if (window.__dtSensorDiagnosticsRehookCount >= 30) {
            clearInterval(rehookTimer);
            logSensor('bridge', { status: 'stable' });
          }
        }, 1000);
      })();
    ''';

    await _controller.runJavaScript(script);
  }

  Future<void> _injectNativeOrientationBridge() async {
    const script = '''
      (function() {
        if (window.__dtNativeOrientationBridgeInstalled) {
          return;
        }

        window.__dtNativeOrientationBridgeInstalled = true;

        function isFiniteNumber(value) {
          return typeof value === 'number' && isFinite(value);
        }

        function normalizeHeading(value) {
          var n = Number(value);
          if (!isFiniteNumber(n)) {
            return null;
          }
          n = ((n % 360) + 360) % 360;
          return n;
        }

        function logNative(type, payload) {
          if (!window.__dtSensorVerbose && type !== 'bridge-native' && type !== 'native-wins') {
            return;
          }
          try {
            console.log('[DT_SENSOR][' + type + '] ' + JSON.stringify(payload || {}));
          } catch (_) {}
        }

        window.__dtNativeOrientationState = {
          enabled: true,
          lockNativeWins: true,
          lastHeading: null,
          lastSource: null,
          lastUpdateTs: 0
        };

        function applyNativeHeading(heading, source) {
          var state = window.__dtNativeOrientationState;

          function dispatchSyntheticOrientationEvents() {
            try {
              var eventTypes = ['deviceorientation', 'deviceorientationabsolute'];

              for (var i = 0; i < eventTypes.length; i++) {
                var evt = new Event(eventTypes[i]);

                Object.defineProperty(evt, 'alpha', { value: heading, enumerable: true });
                Object.defineProperty(evt, 'beta', { value: 0, enumerable: true });
                Object.defineProperty(evt, 'gamma', { value: 0, enumerable: true });
                Object.defineProperty(evt, 'absolute', { value: true, enumerable: true });
                Object.defineProperty(evt, 'webkitCompassHeading', { value: heading, enumerable: true });
                Object.defineProperty(evt, 'webkitCompassAccuracy', { value: 1, enumerable: true });
                Object.defineProperty(evt, '__dtNativeSynthetic', { value: true, enumerable: true });
                Object.defineProperty(evt, '__dtNativeSource', { value: source || 'native', enumerable: true });

                window.dispatchEvent(evt);
              }

              return true;
            } catch (_) {
              return false;
            }
          }

          if (typeof window.updateMapOrientation === 'function') {
            window.updateMapOrientation(heading, source || 'native');
            return 'updateMapOrientation';
          }

          if (typeof window.simulateDeviceOrientation === 'function') {
            window.simulateDeviceOrientation(heading, source || 'native');
            return 'simulateDeviceOrientation';
          }

          if (dispatchSyntheticOrientationEvents()) {
            return 'synthetic-deviceorientation';
          }

          try {
            var evt = new CustomEvent('dt-native-heading', {
              detail: {
                headingDegrees: heading,
                source: source || 'native'
              }
            });
            window.dispatchEvent(evt);
            return 'dt-native-heading-event';
          } catch (_) {
            return 'none';
          }
        }

        function wrapNativeWins() {
          if (typeof window.updateMapOrientation !== 'function') {
            return;
          }

          if (window.updateMapOrientation.__dtNativeWinsWrapped) {
            return;
          }

          var originalUpdateMapOrientation = window.updateMapOrientation;
          var wrapped = function(targetDegrees, source) {
            var state = window.__dtNativeOrientationState;
            var normalizedSource = (source || '').toString();

            if (state && state.enabled && state.lockNativeWins && normalizedSource.indexOf('native') !== 0) {
              var ageMs = Date.now() - (state.lastUpdateTs || 0);
              if (isFiniteNumber(state.lastHeading) && ageMs >= 0 && ageMs < 2500) {
                logNative('native-wins', {
                  droppedSource: normalizedSource || 'unknown',
                  droppedTarget: targetDegrees,
                  forcedHeading: state.lastHeading,
                  ageMs: ageMs
                });
                return originalUpdateMapOrientation.call(this, state.lastHeading, 'native-lock');
              }
            }

            return originalUpdateMapOrientation.apply(this, arguments);
          };

          wrapped.__dtNativeWinsWrapped = true;
          window.updateMapOrientation = wrapped;
        }

        window.DigitalTrackNativeOrientation = {
          setEnabled: function(enabled) {
            window.__dtNativeOrientationState.enabled = !!enabled;
          },
          setLockNativeWins: function(lockEnabled) {
            window.__dtNativeOrientationState.lockNativeWins = !!lockEnabled;
          },
          getState: function() {
            return Object.assign({}, window.__dtNativeOrientationState);
          },
          ingestHeading: function(headingDegrees, source) {
            var normalized = normalizeHeading(headingDegrees);
            if (!isFiniteNumber(normalized)) {
              return false;
            }

            var state = window.__dtNativeOrientationState;
            state.lastHeading = normalized;
            state.lastSource = source || 'native';
            state.lastUpdateTs = Date.now();

            logNative('native-heading', {
              headingDegrees: normalized,
              source: state.lastSource,
              lockNativeWins: !!state.lockNativeWins,
              enabled: !!state.enabled
            });

            if (!state.enabled) {
              return true;
            }

            var strategy = applyNativeHeading(normalized, state.lastSource);
            logNative('native-apply', {
              strategy: strategy,
              headingDegrees: normalized,
              source: state.lastSource
            });

            return true;
          }
        };

        wrapNativeWins();
        logNative('bridge-native', { status: 'installed' });

        var rehookCounter = 0;
        var rehookTimer = setInterval(function() {
          rehookCounter += 1;
          wrapNativeWins();
          if (rehookCounter >= 30) {
            clearInterval(rehookTimer);
            logNative('bridge-native', { status: 'stable' });
          }
        }, 1000);
      })();
    ''';

    await _controller.runJavaScript(script);
    _nativeOrientationBridgeReady = true;
  }

  Future<void> _pushLatestNativeHeadingToWeb() async {
    final heading = _lastNativeHeadingDegrees;
    if (heading == null) {
      return;
    }
    await _pushNativeHeadingToWeb(heading);
  }

  Future<void> _pushNativeHeadingToWeb(double headingDegrees) async {
    if (!_nativeOrientationBridgeReady) {
      return;
    }

    final heading = headingDegrees.toStringAsFixed(2);
    final script = '''
      (function() {
        if (!window.DigitalTrackNativeOrientation || typeof window.DigitalTrackNativeOrientation.ingestHeading !== 'function') {
          return;
        }
        window.DigitalTrackNativeOrientation.ingestHeading($heading, 'native-flutter-compass');
      })();
    ''';

    try {
      await _controller.runJavaScript(script);
    } catch (_) {
      // Ignore transient errors during page navigation.
    }
  }

  Future<void> _ensureServiceWorkerRegistration() async {
    const script = '''
      (function() {
        if (!window.__digitalTrackFlutterApp) return;
        if (!('serviceWorker' in navigator)) return;
        if (!location || !location.origin || location.origin.indexOf('http://localhost:8088') !== 0) return;

        function tryRegister(path) {
          return navigator.serviceWorker.register(path).catch(function() { return null; });
        }

        navigator.serviceWorker.getRegistration().then(function(reg) {
          if (reg) return reg;
          return tryRegister('/service-worker.js').then(function(r) {
            if (r) return r;
            return tryRegister('/sw.js');
          });
        }).catch(function() {
          return null;
        });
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
        await _syncDeviceIdFromWebSession();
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
    await _ensureServiceWorkerRegistration();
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
    if (mounted) {
      setState(() {
        _isLoading = true;
        _hasLoadError = false;
      });
    }
    await _controller.loadRequest(Uri.parse(_currentUrl));
  }

  String _buildFriendlyErrorMessage(String? technicalMessage) {
    final isLocalhostTarget = _currentUrl.contains('localhost:8088');
    if (isLocalhostTarget) {
      return 'Impossibile raggiungere la PWA su localhost:8088. ';
    }

    if (technicalMessage == null || technicalMessage.trim().isEmpty) {
      return 'La pagina non e disponibile in questo momento.';
    }

    return 'Errore nel caricamento della pagina: $technicalMessage';
  }

  Widget _buildFriendlyErrorPanel() {
    return Container(
      color: Colors.white,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.wifi_off, size: 48, color: Colors.black54),
            const SizedBox(height: 12),
            const Text(
              'Pagina non disponibile',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              _loadErrorMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black87),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _reloadWithLatestSettings,
              child: const Text('Riprova'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const MainScreen()),
                );
              },
              child: const Text('Apri Traccar Client'),
            ),
          ],
        ),
      ),
    );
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
          if (_hasLoadError) _buildFriendlyErrorPanel(),
        ],
      ),
    );
  }
}
