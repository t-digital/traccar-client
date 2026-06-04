# REASUME DT Integration

## Scope
This document summarizes the DigitalTrack WebView integration implemented in traccar-client.

Goal:
- Add a new optional WebView screen in traccar-client.
- Reuse existing tracking stack already present in traccar-client.
- Avoid implementing a second tracking service.
- Keep compatibility with Android and iOS.

Date:
- 2026-06-03

## Source Applications

### DigitalTrackApp
- Technology: Kotlin Android app.
- Relevant behavior observed in DigitalTrackApp:
  - Embedded WebView for map/navigation pages.
  - JavaScript bridge exposed as Android and DigitalTrackNotification.
  - Foreground location service with notification control.
  - Session sync and Traccar-related helper calls from WebView.

### traccar-client
- Technology: Flutter app.
- Existing tracking stack (already present before integration):
  - GeolocationService uses TraccarClientSdk.
  - Tracking actions already available:
    - start
    - stop
    - requestPosition
    - isTracking
    - logs access
- Conclusion:
  - No new native tracking engine required.
  - WebView should call existing Flutter tracking APIs.

## Strategy Applied

Chosen strategy:
- Add a new Flutter WebView screen.
- Introduce a lightweight JS compatibility bridge in Flutter WebView.
- Map web commands to existing GeolocationService and TraccarClientSdk methods.
- Add configurable WebView URL in app settings.

Why this strategy:
- Preserves traccar-client architecture.
- Works on Android and iOS from a single Flutter code path.
- Avoids duplicate tracking services and conflicting background behavior.

## Implemented Changes

### 1) Dependency added
File updated:
- pubspec.yaml

Change:
- Added dependency webview_flutter: ^4.13.0

### 2) New WebView screen
File created:
- lib/digitaltrack_webview_screen.dart

Main features:
- Loads URL from preference webview_url, fallback to https://digital-track.com/.
- JavaScript enabled.
- Navigation delegate with loading indicator behavior.
- JS channel DigitalTrackApp for receiving commands from web content.
- Compatibility injection script defines bridge objects expected by legacy pages:
  - window.Android
  - window.DigitalTrackNotification
- Supported command mapping:
  - startTracking -> GeolocationService.tracker.start(Preferences.buildConfig())
  - stopTracking -> GeolocationService.tracker.stop()
  - requestPosition -> GeolocationService.tracker.requestPosition(Preferences.buildConfig())
  - restoreNotification -> GeolocationService.restartIfTracking()
  - syncSession -> accepted and ignored safely in Flutter layer
- Tracking state sync to web page every 10 seconds and on page finish:
  - window.__digitalTrackNativeState = { trackingEnabled, configuredUrl }
  - Calls window.onNativeTrackingState(...) if defined by page.
- Toolbar actions:
  - Refresh page
  - Reload URL from latest settings

Safety handling:
- URL sanitation helper avoids invalid URL crashes and uses fallback.
- Explicit returns in switch cases to prevent accidental fall-through.

### 3) Main screen navigation
File updated:
- lib/main_screen.dart

Change:
- Added a button opening DigitalTrackWebviewScreen.

### 4) New app preference for WebView URL
File updated:
- lib/preferences.dart

Changes:
- Added key webview_url.
- Added webview_url to allowList cache.
- Added default value https://digital-track.com/.

### 5) Settings UI for WebView URL
File updated:
- lib/settings_screen.dart

Change:
- Added editable setting row:
  - DigitalTrack WebView URL

### 6) Configuration URI support
File updated:
- lib/configuration_service.dart

Change:
- applyUri now supports setting webview_url when provided in query params.

## Files Modified
- pubspec.yaml
- lib/digitaltrack_webview_screen.dart (new)
- lib/main_screen.dart
- lib/preferences.dart
- lib/settings_screen.dart
- lib/configuration_service.dart

## JavaScript Bridge Compatibility

Implemented compatibility surface:
- window.Android.restoreNotification()
- window.Android.updateTraccarSession()
- window.Android.requestSinglePosition()
- window.Android.startTracking()
- window.Android.stopTracking()
- window.DigitalTrackNotification.restoreNotification()

Behavior notes:
- updateTraccarSession maps to syncSession command and is intentionally no-op in Flutter integration.
- Session extraction/cookie parsing logic from Android native WebView is not reproduced in Flutter because tracking runtime in traccar-client already uses TraccarClientSdk configuration.

## iOS Considerations
- Integration is Flutter-level and therefore cross-platform.
- Existing iOS Info.plist already contains NSAppTransportSecurity with NSAllowsArbitraryLoads true.
- This allows HTTP/HTTPS targets for WebView in development and production contexts where applicable.

## Android Considerations
- No new Android Activity/Service/MethodChannel added.
- Existing Android tracking in TraccarClientSdk remains the single source of truth.

## What Was Intentionally Not Added
- No duplicate native tracking service in Kotlin/Swift.
- No MethodChannel-based custom location engine.
- No replacement of traccar-client tracking lifecycle.

Reason:
- Prevent duplicated background behavior and service conflicts.

## Validation Performed
- Static diagnostics on modified Dart files and pubspec reported no errors.

Environment limitation encountered:
- Flutter CLI was not available in current terminal context during implementation validation.
- Command attempt returned flutter: command not found.

## Required Local Validation Steps
Run inside traccar-client:
1. flutter pub get
2. flutter analyze
3. flutter run (Android)
4. flutter run (iOS)

Functional checks:
1. Open main screen and tap DigitalTrack WebView.
2. Verify page loads from configured URL.
3. From web page JS, call bridge methods and verify:
   - startTracking starts tracker
   - stopTracking stops tracker
   - requestSinglePosition triggers position request
4. Verify settings change for DigitalTrack WebView URL takes effect.
5. Verify periodic native state updates are received by web page if onNativeTrackingState exists.

## Known Gaps / Follow-up
Potential follow-up if web app expects more native APIs:
- Add additional bridge methods beyond the currently mapped set.
- Add explicit structured result callbacks to JS for command success/failure.
- Add stronger telemetry for bridge command usage.

## Operational Recommendation
- Keep traccar-client tracking as the only background tracking implementation.
- Treat DigitalTrack WebView as an optional UI layer consuming existing tracker actions.
- Extend bridge surface only when required by real web page behavior.
