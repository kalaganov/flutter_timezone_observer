import 'dart:async';
import 'dart:developer';
import 'dart:js_interop';

import 'package:flutter_timezone_observer/flutter_timezone_observer_platform_interface.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart' show Registrar;

/// The value reported when the browser does not expose an IANA timezone.
const String _unknownTimezone = 'unknown';

/// The interval used to poll the browser for timezone changes.
const Duration _defaultPollInterval = Duration(seconds: 5);

/// A web implementation of [FlutterTimezoneObserverPlatform].
///
/// The IANA timezone name is read from the browser via
/// `Intl.DateTimeFormat().resolvedOptions().timeZone`.
///
/// ---
///
/// **Note:** browsers do not broadcast a "timezone changed" event, so changes
/// cannot be observed the way they are on Android and iOS. Instead, this
/// implementation detects them by re-reading the browser value:
///
/// 1. Every 5 seconds while the page is visible.
/// 2. Immediately when the page becomes visible again or the window regains
///    focus — the usual path when the user changes the timezone in the OS
///    settings and switches back to the browser.
///
/// Polling is suspended while the page is hidden, since browsers throttle
/// timers in background tabs anyway.
class FlutterTimezoneObserverWeb extends FlutterTimezoneObserverPlatform {
  /// Creates a web implementation of [FlutterTimezoneObserverPlatform].
  ///
  /// [pollInterval] controls how often the browser is polled for a new
  /// timezone while the page is visible. Pass [Duration.zero] to disable
  /// polling entirely and rely on visibility and focus events only.
  ///
  /// [timezoneReader] overrides how the timezone is read. It is meant for
  /// tests; production code should leave it `null`.
  FlutterTimezoneObserverWeb({
    Duration pollInterval = _defaultPollInterval,
    String Function()? timezoneReader,
  }) : _pollInterval = pollInterval,
       _readTimezone = timezoneReader ?? _readBrowserTimezone;

  /// Registers this class as the default instance of
  /// [FlutterTimezoneObserverPlatform].
  static void registerWith(Registrar registrar) {
    FlutterTimezoneObserverPlatform.instance = FlutterTimezoneObserverWeb();
  }

  final Duration _pollInterval;
  final String Function() _readTimezone;

  Stream<String>? _cachedStream;
  Timer? _pollTimer;
  JSFunction? _visibilityListener;
  JSFunction? _focusListener;
  String? _lastKnownTimezone;

  late final StreamController<String> _controller =
      StreamController<String>.broadcast(
        onListen: _startWatching,
        onCancel: _stopWatching,
      );

  /// Fetches the current IANA timezone name from the browser.
  @override
  Future<String> get currentTimezone async => _readTimezone();

  /// A [Stream] that emits the new IANA timezone name whenever
  /// the browser reports a different one.
  @override
  Stream<String> get onTimezoneChanged => _cachedStream ??= _controller.stream;

  void _startWatching() {
    // The current zone becomes the baseline: subscribing is not an event,
    // and a change that happened while nobody listened is not replayed.
    _lastKnownTimezone = _readTimezone();
    _visibilityListener = ((JSAny? _) => _onVisibilityChanged()).toJS;
    _focusListener = ((JSAny? _) => _checkForChange()).toJS;
    _document.addEventListener('visibilitychange', _visibilityListener!);
    _window.addEventListener('focus', _focusListener!);
    if (_isPageVisible) _startPolling();
  }

  void _stopWatching() {
    _stopPolling();
    final visibilityListener = _visibilityListener;
    if (visibilityListener != null) {
      _document.removeEventListener('visibilitychange', visibilityListener);
      _visibilityListener = null;
    }
    final focusListener = _focusListener;
    if (focusListener != null) {
      _window.removeEventListener('focus', focusListener);
      _focusListener = null;
    }
  }

  void _startPolling() {
    if (_pollInterval <= Duration.zero) return;
    _pollTimer ??= Timer.periodic(_pollInterval, (_) => _checkForChange());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _onVisibilityChanged() {
    if (!_isPageVisible) {
      _stopPolling();
      return;
    }
    _checkForChange();
    _startPolling();
  }

  bool get _isPageVisible => _document.visibilityState != 'hidden';

  void _checkForChange() {
    final timezone = _readTimezone();
    if (timezone == _lastKnownTimezone) return;
    _lastKnownTimezone = timezone;
    _controller.add(timezone);
  }
}

/// Reads the IANA timezone name the browser resolved for this device.
String _readBrowserTimezone() {
  try {
    // A new formatter is needed on every read: `Intl.DateTimeFormat` resolves
    // the timezone once, when it is constructed, so a cached instance would
    // keep reporting the timezone that was active back then.
    final timezone = _DateTimeFormat().resolvedOptions().timeZone;
    if (timezone == null || timezone.isEmpty) return _unknownTimezone;
    return timezone;
  } on Object catch (e, st) {
    log(
      'Failed to get timezone. Browser error.',
      name: 'FlutterTimezoneObserver',
      error: e,
      stackTrace: st,
    );
    return _unknownTimezone;
  }
}

@JS('document')
external _Document get _document;

@JS('window')
external _EventTarget get _window;

/// The minimal `Intl.DateTimeFormat` surface needed to resolve the timezone.
@JS('Intl.DateTimeFormat')
extension type _DateTimeFormat._(JSObject _) implements JSObject {
  external factory _DateTimeFormat();

  external _ResolvedOptions resolvedOptions();
}

/// The options `Intl.DateTimeFormat` resolved for the current locale.
extension type _ResolvedOptions._(JSObject _) implements JSObject {
  external String? get timeZone;
}

/// The minimal `EventTarget` surface needed to observe browser events.
extension type _EventTarget._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);

  external void removeEventListener(String type, JSFunction listener);
}

/// The minimal `document` surface needed to observe page visibility.
extension type _Document._(JSObject _) implements _EventTarget {
  external String get visibilityState;
}
