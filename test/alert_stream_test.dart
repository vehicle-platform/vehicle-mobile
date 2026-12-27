import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/services/alerts/alert_controller.dart';
import 'package:vehicle_mobile/services/alerts/alert_http.dart';
import 'package:vehicle_mobile/services/alerts/alert_prefs.dart';
import 'package:vehicle_mobile/services/alerts/sse.dart';
import 'package:vehicle_mobile/services/auth_events.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/signed_in.dart';

String _event(String name, Map<String, Object?> data) =>
    'event: $name\ndata: ${jsonEncode(data)}\n\n';

Map<String, Object?> _alert({
  String event = 'alert',
  String rule = 'ALR-001',
  String cls = 'P1',
  bool speak = true,
  int? id = 7,
  String? reason,
}) =>
    {
      'event': event,
      'id': id,
      'rule_id': rule,
      'class': cls,
      'severity': cls == 'P1' ? 'critical' : 'warning',
      'text': 'Coolant temperature high',
      'detail': 'Coolant 112 degC',
      'value': 112.0,
      'unit': 'degC',
      'device_id': 'bike-1',
      'ts': '2026-11-26T09:00:00.000Z',
      'speak': speak,
      'reason': reason,
    };

/// A scripted server: each `open` hands out the next controller.
class FakeServer {
  final List<StreamController<List<int>>> streams = [];
  final List<Uri> urls = [];
  final List<Map<String, String>> headers = [];
  Object? failWith;

  Future<Stream<List<int>>> open(Uri url, Map<String, String> h) async {
    urls.add(url);
    headers.add(h);
    final f = failWith;
    if (f != null) throw f;
    final c = StreamController<List<int>>();
    streams.add(c);
    return c.stream;
  }

  void send(String text, {int stream = -1}) =>
      streams[stream < 0 ? streams.length - 1 : stream].add(utf8.encode(text));
}

class _BrokenPrefs extends AlertPrefs {
  const _BrokenPrefs();

  @override
  Future<Map<String, AlertType>> remember(LiveAlert alert) =>
      throw StateError('no settings');
}

/// The first alert of a type is written to the device before it is shown.
class _SlowPrefs extends AlertPrefs {
  const _SlowPrefs();

  @override
  Future<Map<String, AlertType>> remember(LiveAlert alert) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return super.remember(alert);
  }
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('SSE parser', () {
    test('events, heartbeat comments, CRLF and split chunks', () async {
      const raw = ': heartbeat\r\n\r\nevent: alert\r\ndata: {"a":1}\r\n\r\n'
          'event: clear\ndata: {"b":2}\n\n';
      final bytes = utf8.encode(raw);
      const cut = 23;
      final events = await parseSse(Stream.fromIterable(
              [bytes.sublist(0, cut), bytes.sublist(cut)]))
          .toList();
      expect([for (final e in events) (e.event, e.data)],
          [('alert', '{"a":1}'), ('clear', '{"b":2}')]);
    });

    test('a multi-byte character split across chunks survives', () async {
      final bytes = utf8.encode('event: alert\ndata: °C\n\n');
      final events = await parseSse(Stream.fromIterable(
              [bytes.sublist(0, 20), bytes.sublist(20)]))
          .toList();
      expect(events.single.data, '°C');
    });
  });

  group('LiveAlert', () {
    test('parses an alert and a clear; ignores malformed payloads', () {
      final a = LiveAlert.tryParse('alert', _alert())!;
      expect(a.alertClass, LiveAlertClass.p1);
      expect(a.value, 112.0);
      expect(a.speak, isTrue);
      expect(a.key, 'bike-1|ALR-001');
      final c = LiveAlert.tryParse('clear', _alert(event: 'clear', reason: 'recovered'))!;
      expect(c.isClear, isTrue);
      expect(c.reason, 'recovered');
      expect(LiveAlert.tryParse('alert', {'rule_id': 'x'}), isNull);
      expect(LiveAlert.tryParse('alert', 'nope'), isNull);
      expect(LiveAlert.tryParse('alert', _alert(cls: 'P3')), isNull);
    });
  });

  group('LiveAlert.isAbout', () {
    LiveAlert parse(Map<String, Object?> extra) =>
        LiveAlert.tryParse('alert', {..._alert(), ...extra})!;

    test('matches by the server signal field exactly', () {
      final a = parse({'signal': 'did.COOLANT_TEMP', 'unit': 'degC'});
      expect(a.didName, 'COOLANT_TEMP');
      expect(a.isAbout('COOLANT_TEMP', 'degC'), isTrue);
      // Same unit, other signal: no match when the signal is known.
      expect(a.isAbout('INTAKE_AIR_TEMP', 'degC'), isFalse);
    });

    test('a derived signal never tints a DID readout', () {
      final a = parse({'signal': 'derived.charging_balance', 'unit': 'V'});
      expect(a.didName, isNull);
      expect(a.isAbout('BATTERY_VOLTAGE', 'V'), isFalse);
    });

    test('an older server without the signal field falls back to the unit', () {
      final a = parse({'unit': 'C'});
      expect(a.signal, isNull);
      expect(a.isAbout('COOLANT_TEMP', 'degC'), isTrue);
      expect(a.isAbout('COOLANT_TEMP', '°C'), isTrue);
      expect(a.isAbout('BATTERY_VOLTAGE', 'V'), isFalse);
      expect(parse({'unit': ''}).isAbout('BATTERY_VOLTAGE', 'V'), isFalse);
    });
  });

  group('AlertController', () {
    late FakeServer server;
    late List<String> spoken;
    var reconnects = 0;

    AlertController make({
      Duration p1 = const Duration(seconds: 30),
      Duration p2 = const Duration(seconds: 12),
      String? Function()? locale,
      AlertPrefs prefs = const AlertPrefs(),
      Duration idle = alertStreamIdleTimeout,
      AlertOpener? opener,
    }) {
      reconnects = 0;
      return AlertController(
        settingsStore: signedInStore(),
        opener: opener ?? server.open,
        prefs: prefs,
        idleTimeout: idle,
        onReconnect: () async => reconnects++,
        onSpeak: (a) async => spoken.add(a.text),
        locale: locale,
        backoff: (_) => const Duration(milliseconds: 5),
        p1Display: p1,
        p2Display: p2,
      );
    }

    setUp(() {
      server = FakeServer();
      spoken = [];
    });

    test('connects with the bearer header, shows the alert, hides it on clear',
        () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      expect(server.urls.single.toString(),
          'https://vehicle.example.test/alerts/stream?locale=en');
      expect(server.headers.single['Authorization'], 'Bearer tok');
      expect(c.connected, isTrue);
      expect(reconnects, 1);

      server.send(': heartbeat\n\n');
      server.send(_event('alert', _alert()));
      await _settle();
      expect(c.banner?.text, 'Coolant temperature high');
      expect(c.banner?.alertClass, LiveAlertClass.p1);
      expect(spoken, ['Coolant temperature high']);

      server.send(_event('clear', _alert(event: 'clear', reason: 'recovered')));
      await _settle();
      expect(c.banner, isNull);
    });

    test('an alert cleared while its settings load is neither shown nor '
        'spoken; the next one is', () async {
      final c = make(prefs: const _SlowPrefs());
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(_event('alert', _alert()) +
          _event('clear', _alert(event: 'clear', reason: 'recovered')));
      await _settle();
      expect(c.banner, isNull);
      expect(spoken, isEmpty);

      server.send(_event('alert', _alert()));
      await _settle();
      expect(c.banner?.text, 'Coolant temperature high');
      expect(spoken, ['Coolant temperature high']);
    });

    test('settings that cannot be read do not cost the alert', () async {
      final c = make(prefs: const _BrokenPrefs());
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(_event('alert', _alert()));
      await _settle();
      expect(c.banner?.text, 'Coolant temperature high');
      expect(spoken, ['Coolant temperature high']);
    });

    test('requests the UI locale, unsupported codes fall back to en, and a '
        'change applies on the next reconnect', () async {
      var code = 'tr';
      final c = make(locale: () => code);
      addTearDown(c.dispose);
      c.start();
      await _settle();
      expect(server.urls.last.queryParameters['locale'], 'tr');
      code = 'de';
      await server.streams.last.close();
      await _settle();
      expect(server.urls.length, greaterThan(1));
      expect(server.urls.last.queryParameters['locale'], 'en');
    });

    test('restart opens the stream in the new language; a stopped one stays '
        'closed', () async {
      var code = 'en';
      final c = make(locale: () => code);
      addTearDown(c.dispose);
      c.restart();
      await _settle();
      expect(server.urls, isEmpty);
      c.start();
      await _settle();
      code = 'tr';
      c.restart();
      await _settle();
      expect([for (final u in server.urls) u.queryParameters['locale']],
          ['en', 'tr']);
      expect(server.streams.first.hasListener, isFalse);
      expect(c.connected, isTrue);
      server.send(_event('alert', _alert()));
      await _settle();
      expect(c.banner, isNotNull);
    });

    test('P1 wins over P2; the banner hides after its display time', () async {
      final c = make(p1: const Duration(milliseconds: 60), p2: const Duration(milliseconds: 30));
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(_event('alert', _alert(rule: 'ALR-002', cls: 'P2', speak: false, id: 8)));
      await _settle();
      expect(c.banner?.alertClass, LiveAlertClass.p2);
      server.send(_event('alert', _alert()));
      await _settle();
      expect(c.banner?.alertClass, LiveAlertClass.p1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.banner, isNull);
      expect(spoken, hasLength(2), reason: 'P2 is spoken once, P1 once');
    });

    test('a muted P1 type is silent but still shows its banner; a muted P2 type shows nothing',
        () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(_event('alert', _alert()));
      await _settle();
      expect(spoken, hasLength(1));
      server.send(_event('clear', _alert(event: 'clear')));
      await _settle();

      await const AlertPrefs().setMuted('ALR-001', true);
      server.send(_event('alert', _alert(id: 9)));
      await _settle();
      expect(spoken, hasLength(1), reason: 'voice muted');
      expect(c.banner, isNotNull, reason: 'a P1 banner is never muted');

      server.send(_event('alert', _alert(rule: 'ALR-002', cls: 'P2', speak: false, id: 10)));
      await _settle();
      await const AlertPrefs().setMuted('ALR-002', true);
      server.send(_event('clear', _alert(event: 'clear', rule: 'ALR-002', cls: 'P2')));
      server.send(_event('clear', _alert(event: 'clear')));
      await _settle();
      expect(c.banner, isNull);
      server.send(_event('alert', _alert(rule: 'ALR-002', cls: 'P2', speak: false, id: 11)));
      await _settle();
      expect(c.banner, isNull, reason: 'muted P2 is not shown live');
    });

    test('stop closes the connection at once, also between two alerts',
        () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(': heartbeat\n\n');
      await _settle();
      c.stop();
      await _settle();
      expect(server.streams.single.hasListener, isFalse);
    });

    test('a silent stream is closed and opened again; heartbeats keep it',
        () async {
      final c = make(idle: const Duration(milliseconds: 300));
      addTearDown(c.dispose);
      c.start();
      await _settle();
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        server.send(': heartbeat\n\n');
      }
      expect(server.streams, hasLength(1));

      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(server.streams, hasLength(2));
      expect(server.streams.first.hasListener, isFalse);
      expect(c.connected, isTrue);
    });

    test('a server that never answers the request does not block a retry',
        () async {
      final late = Completer<Stream<List<int>>>();
      var calls = 0;
      final c = make(
        idle: const Duration(milliseconds: 100),
        opener: (url, headers) =>
            calls++ == 0 ? late.future : server.open(url, headers),
      );
      addTearDown(c.dispose);
      c.start();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(calls, 2);
      expect(c.connected, isTrue);

      var closed = false;
      late.complete(
          StreamController<List<int>>(onCancel: () => closed = true).stream);
      await _settle();
      expect(closed, isTrue, reason: 'the late stream is not left open');
    });

    test('reconnects with backoff and pulls the inbox again (no replay)',
        () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      expect(server.streams, hasLength(1));
      await server.streams.first.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(server.streams.length, greaterThanOrEqualTo(2));
      expect(reconnects, greaterThanOrEqualTo(2));
      expect(alertBackoff(0), const Duration(seconds: 1));
      expect(alertBackoff(99), const Duration(seconds: 30));
    });

    test('a 401 reports the ended session and stops; a 404 stops quietly',
        () async {
      final events = <AuthEvent>[];
      final sub = AuthEvents.stream.listen(events.add);
      addTearDown(sub.cancel);
      final c = make();
      addTearDown(c.dispose);
      server.failWith = const AlertHttpException(401);
      c.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events, [AuthEvent.unauthorized]);
      expect(server.urls, hasLength(1));

      final c2 = make();
      addTearDown(c2.dispose);
      server.failWith = const AlertHttpException(404);
      c2.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.urls, hasLength(2));
    });

    test('stop closes the stream and start reopens it', () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      c.stop();
      await _settle();
      expect(c.connected, isFalse);
      c.start();
      await _settle();
      expect(server.streams, hasLength(2));
      expect(c.connected, isTrue);
    });

    test('the alert types are remembered for Settings', () async {
      final c = make();
      addTearDown(c.dispose);
      c.start();
      await _settle();
      server.send(_event('alert', _alert()));
      await _settle();
      final types = await const AlertPrefs().load();
      expect(types['ALR-001']!.text, 'Coolant temperature high');
      expect(types['ALR-001']!.alertClass, LiveAlertClass.p1);
      expect(types['ALR-001']!.muted, isFalse);
      SharedPreferences.setMockInitialValues({});
    });
  });
}
