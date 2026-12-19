# Unreleased

### Changes

* Android: migrate to built-in Kotlin (AGP 9). The plugin no longer applies the Kotlin Gradle Plugin, so Flutter stops warning that it will fail future builds. Requires Flutter 3.44 / Dart 3.12, as Flutter's migration guide asks.

# 1.2.0 (2026-08-21)

### Features

* feat: add web support — the IANA timezone is read from `Intl.DateTimeFormat`, and changes are detected on `visibilitychange` / `focus` and by polling while the page is visible

# 1.1.0 (2026-07-06)

### Features

* feat: add Swift Package Manager support for iOS (CocoaPods remains supported)

# 1.0.1 (2026-02-20)

### Bug Fixes

* fix: cache `onTimezoneChanged` stream to prevent `PlatformException` on repeated subscribe/cancel cycles

# 1.0.0 (2025-11-15)

### Features

* feat: initial release of `flutter_timezone_observer`
