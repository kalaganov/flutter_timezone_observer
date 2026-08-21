@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_timezone_observer/flutter_timezone_observer.dart';
import 'package:flutter_timezone_observer/flutter_timezone_observer_platform_interface.dart';
import 'package:flutter_timezone_observer/flutter_timezone_observer_web.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart' show Registrar;

void main() {
  group('FlutterTimezoneObserverWeb', () {
    group('reading the timezone', () {
      test('currentTimezone returns the zone resolved by the browser',
          () async {
        final expected = _DateTimeFormat().resolvedOptions().timeZone;

        final timezone = await FlutterTimezoneObserverWeb().currentTimezone;

        expect(timezone, expected);
        expect(timezone, isNotEmpty);
        expect(timezone, isNot('unknown'));
      });

      test('currentTimezone reads a fresh value on every call', () async {
        var zone = 'Europe/London';
        final observer = FlutterTimezoneObserverWeb(
          timezoneReader: () => zone,
        );

        expect(await observer.currentTimezone, 'Europe/London');

        zone = 'America/New_York';

        expect(await observer.currentTimezone, 'America/New_York');
      });

      test('currentTimezone falls back to "unknown" when Intl throws',
          () async {
        JSObject failingFormatter() => throw Exception('Intl unavailable');
        _stubDateTimeFormat(failingFormatter.toJS);

        expect(await FlutterTimezoneObserverWeb().currentTimezone, 'unknown');
      });

      test('currentTimezone falls back to "unknown" without a timeZone',
          () async {
        final formatter = JSObject()
          ..setProperty('resolvedOptions'.toJS, JSObject.new.toJS);
        _stubDateTimeFormat((() => formatter).toJS);

        expect(await FlutterTimezoneObserverWeb().currentTimezone, 'unknown');
      });

      test('registerWith wires the web implementation into the public API',
          () async {
        final previous = FlutterTimezoneObserverPlatform.instance;
        addTearDown(() => FlutterTimezoneObserverPlatform.instance = previous);

        FlutterTimezoneObserverWeb.registerWith(Registrar());

        expect(
          FlutterTimezoneObserverPlatform.instance,
          isA<FlutterTimezoneObserverWeb>(),
        );
        expect(
          await FlutterTimezoneObserver.currentTimezone,
          _DateTimeFormat().resolvedOptions().timeZone,
        );
        expect(
          FlutterTimezoneObserver.onTimezoneChanged,
          isA<Stream<String>>(),
        );
      });
    });

    group('polling', () {
      test('emits once the browser reports a new zone', () {
        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => zone,
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          zone = 'America/New_York';
          async.elapse(const Duration(seconds: 5));

          expect(emitted, ['America/New_York']);
          subscription.cancel();
        });
      });

      test('does not emit the initial zone', () {
        fakeAsync((async) {
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => 'Europe/London',
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          async.elapse(const Duration(minutes: 5));

          expect(emitted, isEmpty);
          subscription.cancel();
        });
      });

      test('emits distinct zones only', () {
        fakeAsync((async) {
          final zones = <String>[
            'Europe/London',
            'America/New_York',
            'America/New_York',
            'Asia/Tokyo',
            'Asia/Tokyo',
          ];
          var index = 0;
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () =>
                zones[index < zones.length ? index++ : zones.length - 1],
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          async.elapse(const Duration(seconds: 25));

          expect(emitted, ['America/New_York', 'Asia/Tokyo']);
          subscription.cancel();
        });
      });

      test('a custom interval controls how often the zone is read', () {
        fakeAsync((async) {
          var reads = 0;
          final observer = FlutterTimezoneObserverWeb(
            pollInterval: const Duration(seconds: 1),
            timezoneReader: () {
              reads++;
              return 'Europe/London';
            },
          );
          final subscription = observer.onTimezoneChanged.listen((_) {});

          async.elapse(const Duration(seconds: 10));

          // One read to establish the baseline plus one read per second.
          expect(reads, 11);
          subscription.cancel();
        });
      });

      test('a zero interval disables polling', () {
        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            pollInterval: Duration.zero,
            timezoneReader: () => zone,
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          zone = 'America/New_York';
          async.elapse(const Duration(hours: 1));

          expect(emitted, isEmpty);
          subscription.cancel();
        });
      });

      test('stops when the last listener cancels', () {
        fakeAsync((async) {
          var reads = 0;
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () {
              reads++;
              return 'Europe/London';
            },
          );
          observer.onTimezoneChanged.listen((_) {}).cancel();
          async.flushMicrotasks();
          final readsAfterCancel = reads;

          async.elapse(const Duration(minutes: 5));

          expect(reads, readsAfterCancel);
        });
      });

      test('re-reads the baseline when a new listener subscribes', () {
        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => zone,
          );

          final first = <String>[];
          final firstSubscription =
              observer.onTimezoneChanged.listen(first.add);
          zone = 'America/New_York';
          async.elapse(const Duration(seconds: 5));
          firstSubscription.cancel();
          async.flushMicrotasks();

          // Changed while nobody was listening: it becomes the new baseline
          // and is not replayed, exactly like a native event channel.
          zone = 'Asia/Tokyo';
          final second = <String>[];
          final secondSubscription =
              observer.onTimezoneChanged.listen(second.add);
          async.elapse(const Duration(seconds: 5));

          expect(first, ['America/New_York']);
          expect(second, isEmpty);

          zone = 'Australia/Sydney';
          async.elapse(const Duration(seconds: 5));

          expect(second, ['Australia/Sydney']);
          secondSubscription.cancel();
        });
      });

      test('keeps watching until the last of several listeners cancels', () {
        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => zone,
          );
          final first = <String>[];
          final second = <String>[];
          final firstSubscription =
              observer.onTimezoneChanged.listen(first.add);
          final secondSubscription =
              observer.onTimezoneChanged.listen(second.add);

          zone = 'America/New_York';
          async.elapse(const Duration(seconds: 5));
          firstSubscription.cancel();
          async.flushMicrotasks();

          zone = 'Asia/Tokyo';
          async.elapse(const Duration(seconds: 5));

          expect(first, ['America/New_York']);
          expect(second, ['America/New_York', 'Asia/Tokyo']);
          secondSubscription.cancel();
        });
      });

      test('onTimezoneChanged returns a cached stream', () {
        final observer = FlutterTimezoneObserverWeb();

        expect(observer.onTimezoneChanged, same(observer.onTimezoneChanged));
      });
    });

    group('page visibility', () {
      test('polling does not start while the page is hidden', () {
        _stubVisibility('hidden');

        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => zone,
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          zone = 'America/New_York';
          async.elapse(const Duration(minutes: 5));

          expect(emitted, isEmpty);
          subscription.cancel();
        });
      });

      test('polling is suspended while hidden and resumes when visible', () {
        fakeAsync((async) {
          var zone = 'Europe/London';
          final observer = FlutterTimezoneObserverWeb(
            timezoneReader: () => zone,
          );
          final emitted = <String>[];
          final subscription = observer.onTimezoneChanged.listen(emitted.add);

          _stubVisibility('hidden');
          _document.dispatchEvent(_Event('visibilitychange'));
          zone = 'America/New_York';
          async.elapse(const Duration(minutes: 5));

          expect(emitted, isEmpty, reason: 'must not poll while hidden');

          _stubVisibility('visible');
          _document.dispatchEvent(_Event('visibilitychange'));
          async.flushMicrotasks();

          expect(emitted, ['America/New_York'], reason: 'checked on return');

          zone = 'Asia/Tokyo';
          async.elapse(const Duration(seconds: 5));

          expect(emitted, ['America/New_York', 'Asia/Tokyo']);
          subscription.cancel();
        });
      });
    });

    group('browser events', () {
      test('a window focus event triggers an immediate check', () async {
        var zone = 'Europe/London';
        final observer = FlutterTimezoneObserverWeb(
          pollInterval: Duration.zero,
          timezoneReader: () => zone,
        );
        final emitted = <String>[];
        final subscription = observer.onTimezoneChanged.listen(emitted.add);
        addTearDown(subscription.cancel);

        zone = 'America/New_York';
        _window.dispatchEvent(_Event('focus'));
        await Future<void>.delayed(Duration.zero);

        expect(emitted, ['America/New_York']);
      });

      test('a visibility change triggers an immediate check', () async {
        var zone = 'Europe/London';
        final observer = FlutterTimezoneObserverWeb(
          pollInterval: Duration.zero,
          timezoneReader: () => zone,
        );
        final emitted = <String>[];
        final subscription = observer.onTimezoneChanged.listen(emitted.add);
        addTearDown(subscription.cancel);

        zone = 'America/New_York';
        _document.dispatchEvent(_Event('visibilitychange'));
        await Future<void>.delayed(Duration.zero);

        expect(emitted, ['America/New_York']);
      });

      test('overlapping events emit a single update', () async {
        var zone = 'Europe/London';
        final observer = FlutterTimezoneObserverWeb(
          pollInterval: Duration.zero,
          timezoneReader: () => zone,
        );
        final emitted = <String>[];
        final subscription = observer.onTimezoneChanged.listen(emitted.add);
        addTearDown(subscription.cancel);

        zone = 'America/New_York';
        _document.dispatchEvent(_Event('visibilitychange'));
        _window.dispatchEvent(_Event('focus'));
        _document.dispatchEvent(_Event('visibilitychange'));
        await Future<void>.delayed(Duration.zero);

        expect(emitted, ['America/New_York']);
      });

      test('a cancelled subscription stops listening to browser events',
          () async {
        var reads = 0;
        final observer = FlutterTimezoneObserverWeb(
          pollInterval: Duration.zero,
          timezoneReader: () {
            reads++;
            return 'Europe/London';
          },
        );
        await observer.onTimezoneChanged.listen((_) {}).cancel();
        final readsAfterCancel = reads;

        _window.dispatchEvent(_Event('focus'));
        _document.dispatchEvent(_Event('visibilitychange'));
        await Future<void>.delayed(Duration.zero);

        expect(
          reads,
          readsAfterCancel,
          reason: 'the browser listeners must be removed on cancel',
        );
      });
    });
  });
}

/// Replaces `Intl.DateTimeFormat` for the duration of the test.
void _stubDateTimeFormat(JSFunction constructor) {
  final original = _intl.getProperty<JSAny?>('DateTimeFormat'.toJS);
  _intl.setProperty('DateTimeFormat'.toJS, constructor);
  addTearDown(() => _intl.setProperty('DateTimeFormat'.toJS, original));
}

/// Replaces `document.visibilityState` for the duration of the test.
void _stubVisibility(String state) {
  _defineProperty(
    _document,
    'visibilityState',
    <String, Object>{'value': state, 'configurable': true}.jsify()! as JSObject,
  );
  addTearDown(() => _document.delete('visibilityState'.toJS));
}

@JS('Intl')
external JSObject get _intl;

@JS('Object.defineProperty')
external void _defineProperty(
  JSObject target,
  String property,
  JSObject descriptor,
);

@JS('Intl.DateTimeFormat')
extension type _DateTimeFormat._(JSObject _) implements JSObject {
  external factory _DateTimeFormat();

  external _ResolvedOptions resolvedOptions();
}

extension type _ResolvedOptions._(JSObject _) implements JSObject {
  external String? get timeZone;
}

@JS('document')
external _EventTarget get _document;

@JS('window')
external _EventTarget get _window;

extension type _EventTarget._(JSObject _) implements JSObject {
  external void dispatchEvent(_Event event);
}

@JS('Event')
extension type _Event._(JSObject _) implements JSObject {
  external factory _Event(String type);
}
