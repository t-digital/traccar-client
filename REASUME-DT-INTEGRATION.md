# REASUME DT Integration

## Scope

This document summarizes the current DigitalTrack integration implemented in traccar-client.

Goals:

- Start the app directly on the DigitalTrack WebView welcome page.
- Keep traccar-client tracking as the single tracking engine.
- Provide a bridge between PWA and Flutter app navigation/actions.
- Improve UX when localhost PWA is unreachable.
- Port DigitalTrack Android icon and store graphic assets.

Date:

- 2026-06-04

Status:

- Updated with native heading bridge and localhost reverse validation.

## Current Architecture

### Source apps

- DigitalTrackApp: Kotlin Android app with WebView + JS bridge + background tracking service.
- traccar-client: Flutter app with existing TraccarClientSdk-based tracking.

### Applied principle

- No duplicate native tracking service added in Flutter app.
- WebView layer uses existing GeolocationService / TraccarClientSdk behavior.

## Implemented Changes (Updated)

### 1) App startup flow changed to WebView-first

File updated:

- lib/main.dart

Change:

- First screen is now `DigitalTrackWebviewScreen(showAppBar: false)`.
- WebView opens full screen without top bar at startup.

### 2) WebView screen features (expanded)

File updated:

- lib/digitaltrack_webview_screen.dart

Current features:

- Default URL uses preference `webview_url`.
- Fallback URL set to `http://localhost:8088/`.
- JavaScript bridge compatibility injected:
  - `window.Android.*`
  - `window.DigitalTrackNotification.*`
- Web command handling:
  - `startTracking`
  - `stopTracking`
  - `requestPosition`
  - `restoreNotification`
  - `syncSession` (no-op)
  - `openTraccarClient` (opens Flutter traccar-client UI)
- Tracking state push to web page:
  - `window.__digitalTrackNativeState`
  - optional callback `window.onNativeTrackingState(...)`
- Flutter-only PWA injection:
  - Adds `Traccar Client` button under `Strumenti` when loaded in Flutter WebView.
- Android geolocation improvements:
  - Uses Android webview geolocation prompt callback.
  - Requests location permission (`locationWhenInUse`) at runtime.
- Service worker behavior support attempt:
  - Tries registration for localhost pages (`/service-worker.js`, fallback `/sw.js`).

### 2.1) Native orientation channel and lock policy (new)

File updated:

- lib/digitaltrack_webview_screen.dart

Implemented:

- Added native heading stream from Flutter (`flutter_compass`).
- Injected native orientation bridge into WebView:
  - `window.DigitalTrackNativeOrientation.ingestHeading(...)`
  - `window.DigitalTrackNativeOrientation.setEnabled(...)`
  - `window.DigitalTrackNativeOrientation.setLockNativeWins(...)`
  - `window.DigitalTrackNativeOrientation.getState()`
- Added strict `native wins` behavior:
  - When native heading is recent and lock enabled, non-native orientation updates are overridden.
- Native apply strategy order:
  1. `updateMapOrientation(...)` when available
  2. `simulateDeviceOrientation(...)` when available
  3. synthetic `deviceorientation` / `deviceorientationabsolute`
  4. fallback custom event `dt-native-heading`

Observed runtime result (latest):

- Active source is native (`native-flutter-compass`).
- Localhost page receives native updates and applies them through `updateMapOrientation`.

### 3) Friendly offline/error UX (latest improvement)

File updated:

- lib/digitaltrack_webview_screen.dart

Implemented:

- Detects web load errors (for example `ERR_CONNECTION_REFUSED`).
- Shows friendly full-screen fallback panel with:
  - readable message
  - localhost explanation for physical device scenario
  - `Riprova` button
  - `Apri Traccar Client` button
- Error panel persistence fix:
  - Prevents flicker/disappearance caused by intermediate WebView lifecycle events.

### 3.1) Settings URL sync on resume (new)

File updated:

- lib/digitaltrack_webview_screen.dart

Implemented:

- Added lifecycle observer to detect app resume.
- On resume, WebView URL is re-read from `Preferences.webview_url`.
- If changed (for example after editing settings), WebView auto-reloads the new URL.

Purpose:

- Prevents stale session where WebView still shows old host after settings change.

### 4) WebView URL settings and config support

Files updated:

- lib/preferences.dart
- lib/settings_screen.dart
- lib/configuration_service.dart

Changes:

- Added `webview_url` preference key and allowList entry.
- Default `webview_url` now `http://localhost:8088/`.
- Editable setting row available in settings.
- URI config ingestion supports `webview_url`.

### 4.1) Login/session code sync to Device ID (new)

File updated:

- lib/digitaltrack_webview_screen.dart

Implemented:

- Added session sync routine that reads user code from web session:
  - cookie `reg-user`
  - fallback `localStorage['reg-user']`
  - fallback `sessionStorage['reg-user']`
- When a valid value exists, it is written to:
  - `Preferences.id` (`Identificativo dispositivo` in settings)
- Sync triggers:
  - after each page load (`onPageFinished`)
  - periodic sync timer
  - bridge command `syncSession`
- If device ID changes, tracking is restarted to apply new identifier.

### 5) Main screen navigation adjustments

File updated:

- lib/main_screen.dart

Changes:

- Removed redundant WebView launcher button after moving to WebView-first startup.
- Traccar section remains available via bridge button and fallback panel button.

### 6) Android permissions and dependencies for WebView geolocation

Files updated:

- android/app/src/main/AndroidManifest.xml
- pubspec.yaml

Changes:

- Added permissions:
  - `ACCESS_FINE_LOCATION`
  - `ACCESS_COARSE_LOCATION`
- Added dependencies:
  - `webview_flutter_android`
  - `permission_handler`
  - `flutter_compass`

### 7) DigitalTrack icon and store graphics migration

Resources ported into traccar-client:

- Android launcher/adaptive icon resources in `android/app/src/main/res/...`
- Store graphics copied to `android/store-graphics/`

Fixes applied during migration:

- Removed duplicate launcher resources (`ic_launcher.png` vs `ic_launcher.webp`).
- Added missing color resource file:
  - `android/app/src/main/res/values/ic_launcher_background.xml`

## JavaScript Bridge Surface

Supported compatibility methods:

- `window.Android.restoreNotification()`
- `window.Android.updateTraccarSession()`
- `window.Android.requestSinglePosition()`
- `window.Android.startTracking()`
- `window.Android.stopTracking()`
- `window.DigitalTrackNotification.restoreNotification()`

Navigation extension:

- `window.DigitalTrackApp.postMessage('openTraccarClient')`

## Platform Notes

### Android

- Build now succeeds after fixing SSL/cert environment and resource issues.
- Current Kotlin plugin warnings are non-blocking and come from third-party plugins not yet migrated to Flutter built-in Kotlin.

### iOS

- WebView integration remains Flutter-level and cross-platform.
- Existing ATS config allows HTTP/HTTPS targets where configured.

## Validation Summary

- Static diagnostics on modified Dart/manifest files: no errors.
- Build blockers solved:
  - SSL handshake / trust store environment
  - Launcher resource duplicates
  - Missing adaptive icon background color resource
- Runtime UX verified:
  - Full-screen startup WebView
  - Friendly fallback page shown when localhost is unreachable
  - Fallback page no longer flickers/disappears

- Native orientation verification completed:
  - `DT_SENSOR` logs show native heading ingestion and application.
  - `native-apply` strategy reaches `updateMapOrientation` on localhost page.

- Localhost routing verification completed:
  - `adb reverse tcp:8088 tcp:8088` configured.
  - WebView runtime confirmed on `http://localhost:8088/...`.

- Log noise reduction applied:
  - Native heading push throttled in Flutter using min interval + min angular delta.
  - JS diagnostics for `orientation` now deduplicated/throttled for near-identical samples.

## Known Operational Caveat

- On physical Android devices, `localhost` points to the device itself.
- If DigitalTrack server runs on developer PC, use PC LAN IP in `webview_url` instead of `localhost`.

Additional note:

- For USB-connected local testing, `adb reverse tcp:8088 tcp:8088` allows device `localhost:8088` to target host port 8088.

## Recommendations

- Keep traccar-client tracking as single source of truth.
- Keep WebView as UI integration layer.
- Extend bridge only when real PWA behavior requires additional methods.
