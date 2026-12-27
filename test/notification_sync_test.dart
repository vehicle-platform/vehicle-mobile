import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/services/alerts/alert_prefs.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/host_resolver.dart';
import 'package:vehicle_mobile/services/host_store.dart';
import 'package:vehicle_mobile/services/notifications/notification_center.dart';
import 'package:vehicle_mobile/services/notifications/notification_store.dart';
import 'package:vehicle_mobile/services/notifications/notification_sync.dart';
import 'package:vehicle_mobile/services/notifications_client.dart';
import 'package:vehicle_mobile/services/voice/critical_announcer.dart';

import 'notifications_client_test.dart' show note;
import 'support/memory_secrets.dart';
import 'support/signed_in.dart';

/// Serves a growing inbox honouring since_id / limit like the server.
class FakeServer {
  final List<Map<String, Object?>> all = [];
  final List<int> sinceIds = [];
  int status = 200;

  MockClient get client => MockClient((req) async {
        if (status != 200) return http.Response('x', status);
        if (req.method == 'POST') return http.Response('', 204);
        final since = int.parse(req.url.queryParameters['since_id']!);
        final limit = int.parse(req.url.queryParameters['limit']!);
        sinceIds.add(since);
        final items = [
          for (final n in all)
            if ((n['id'] as int) > since) n
        ].take(limit).toList();
        return http.Response(
            jsonEncode({
              'notifications': items,
              'latest_id': all.isEmpty ? 0 : all.last['id']
            }),
            200);
      });
}

NotificationSync _sync(FakeServer server, AppSettingsStore store,
        {int pageLimit = 100, int maxPages = 10}) =>
    NotificationSync(
      settingsStore: store,
      client: NotificationsClient(httpClient: server.client),
      pageLimit: pageLimit,
      maxPages: maxPages,
    );

void main() {
  late AppSettingsStore store;
  late FakeServer server;

  setUp(() {
    store = signedInStore();
    server = FakeServer();
  });

  test('first pull asks since_id=0, the next one the highest id seen',
      () async {
    server.all.addAll([note(1), note(2)]);
    final sync = _sync(server, store);
    final first = await sync.pull();
    expect(first.state, SyncState.ok);
    expect(first.fresh.map((n) => n.id), [1, 2]);
    expect(await const NotificationStore().lastSeenId('h1'), 2);

    server.all.add(note(3));
    final second = await sync.pull();
    expect(second.fresh.map((n) => n.id), [3]);
    expect(server.sinceIds, [0, 2]);
  });

  test('alert types in the inbox can be muted, a mute is kept', () async {
    Map<String, Object?> alert(int id, String rule, String severity) => {
          ...note(id),
          'kind': 'anomaly',
          'severity': severity,
          'title': 'Text of $rule $id',
          'rule_id': rule,
        };
    server.all.addAll([
      note(1),
      alert(2, 'coolant_high', 'critical'),
      alert(3, 'battery_low', 'warning'),
      alert(4, 'coolant_high', 'critical'),
    ]);
    const prefs = AlertPrefs();
    await _sync(server, store).pull();
    var types = await prefs.load();
    expect(types.keys, unorderedEquals(['coolant_high', 'battery_low']));
    expect(types['coolant_high']!.alertClass, LiveAlertClass.p1);
    expect(types['coolant_high']!.text, 'Text of coolant_high 4'); // newest
    expect(types['battery_low']!.alertClass, LiveAlertClass.p2);

    await prefs.setMuted('coolant_high', true);
    server.all.add(alert(5, 'coolant_high', 'critical'));
    await _sync(server, store).pull();
    types = await prefs.load();
    expect(types['coolant_high']!.muted, isTrue);
  });

  test('the pull asks for the texts in the UI locale', () async {
    final seen = <String?>[];
    final sync = NotificationSync(
      settingsStore: store,
      client: NotificationsClient(httpClient: MockClient((req) async {
        seen.add(req.url.queryParameters['locale']);
        return http.Response(
            jsonEncode({'notifications': [], 'latest_id': 0}), 200);
      })),
    );
    await sync.pull(locale: () => 'tr');
    await sync.pull(locale: () => 'fr');
    await sync.pull();
    expect(seen, ['tr', 'en', null]);
  });

  test('nothing new means nothing fresh (dedupe)', () async {
    server.all.add(note(1));
    final sync = _sync(server, store);
    await sync.pull();
    final again = await sync.pull();
    expect(again.fresh, isEmpty);
    expect(again.fetched, isEmpty);
  });

  test('a full pull rebuilds the inbox but only newer ids are fresh', () async {
    server.all.addAll([note(1), note(2), note(3)]);
    final sync = _sync(server, store);
    await sync.pull();
    server.all.add(note(4));
    final full = await sync.pull(full: true);
    expect(full.fetched.map((n) => n.id), [1, 2, 3, 4]);
    expect(full.fresh.map((n) => n.id), [4]);
  });

  test('pages through the answer when the limit is reached', () async {
    server.all.addAll([for (var i = 1; i <= 5; i++) note(i)]);
    final r = await _sync(server, store, pageLimit: 2).pull();
    expect(r.fetched.map((n) => n.id), [1, 2, 3, 4, 5]);
    expect(server.sinceIds, [0, 2, 4]);
    expect(await const NotificationStore().lastSeenId('h1'), 5);
  });

  test('a full pull of a long inbox returns the newest entries', () async {
    server.all.addAll([for (var i = 1; i <= 9; i++) note(i)]);
    await const NotificationStore().saveLastSeenId('h1', 9);
    final sync = _sync(server, store, pageLimit: 2, maxPages: 3);
    expect((await sync.pull(full: true)).fetched.map((n) => n.id),
        [4, 5, 6, 7, 8, 9]);

    server.all.addAll([note(10), note(11), note(12)]);
    final r = await sync.pull(full: true);
    expect(r.fetched.map((n) => n.id), [4, 5, 6, 7, 8, 9, 10, 11, 12]);
    expect(r.fresh.map((n) => n.id), [10, 11, 12]);
  });

  test('a full pull starts from 0 when the server inbox was started anew',
      () async {
    server.all.addAll([note(1), note(2)]);
    await const NotificationStore().saveLastSeenId('h1', 5000);
    final r = await _sync(server, store).pull(full: true);
    expect(r.fetched.map((n) => n.id), [1, 2]);
  });

  test('the stored id never moves backwards', () async {
    const s = NotificationStore();
    await s.saveLastSeenId('h1', 9);
    await s.saveLastSeenId('h1', 4);
    expect(await s.lastSeenId('h1'), 9);
  });

  test('last seen id is kept per host', () async {
    const s = NotificationStore();
    await s.saveLastSeenId('a', 3);
    expect(await s.lastSeenId('b'), 0);
  });

  test('404 -> notSupported, 401 -> unauthorized, 500 -> failed', () async {
    final sync = _sync(server, store);
    server.status = 404;
    expect((await sync.pull()).state, SyncState.notSupported);
    server.status = 401;
    expect((await sync.pull()).state, SyncState.unauthorized);
    server.status = 500;
    expect((await sync.pull()).state, SyncState.failed);
  });

  test('without a session nothing is requested', () async {
    SharedPreferences.setMockInitialValues({});
    final r =
        await _sync(server, const AppSettingsStore(secrets: _Empty())).pull();
    expect(r.state, SyncState.noSession);
    expect(server.sinceIds, isEmpty);
  });

  group('NotificationCenter', () {
    final spoken = <String>[];
    NotificationCenter center({bool announce = true}) {
      spoken.clear();
      return NotificationCenter(
        sync: _sync(server, store),
        announcer: announce
            ? CriticalAnnouncer(speak: (s) async => spoken.add(s))
            : null,
      );
    }

    test('entries are ordered by event time, not by id', () async {
      // The alert of an old ride that was uploaded after a newer one.
      server.all.addAll([
        {...note(1), 'created_utc': '2026-12-24T03:00:00Z'},
        {...note(2), 'created_utc': '2026-12-20T12:00:00Z'},
        {...note(3), 'created_utc': '2026-12-24T03:00:00Z'},
        {...note(4), 'created_utc': 'unknown'},
      ]);
      final c = center();
      await c.refresh();
      expect(c.items.map((n) => n.id), [3, 1, 2, 4]);
      c.dispose();
    });

    test('badge counts unread entries and drops on read', () async {
      server.all.addAll([note(1), note(2, read: true), note(3)]);
      final c = center();
      await c.refresh();
      expect(c.unreadCount, 2);
      expect(c.items.map((n) => n.id), [3, 2, 1]);
      await c.markRead(1);
      expect(c.unreadCount, 1);
      await c.markAllRead();
      expect(c.unreadCount, 0);
      c.dispose();
    });

    test('switching to another host shows its whole inbox', () async {
      final secrets = MemorySecrets();
      signedInStore(secrets: secrets);
      secrets.values[HostStore.tokenKey('h2')] = 'tok2';
      SharedPreferences.setMockInitialValues({
        'hosts.v1': jsonEncode([
          for (final id in ['h1', 'h2'])
            {'id': id, 'name': id, 'base_url': 'https://$id.example.test'}
        ]),
        'notifications.h2.last_id': 2, // seen in an earlier session
      });
      var reachable = 'h1.example.test';
      store = AppSettingsStore(
          secrets: secrets,
          probeClient: MockClient((req) async =>
              http.Response('', req.url.host == reachable ? 200 : 503)));
      HostResolver.invalidate();
      addTearDown(HostResolver.invalidate);
      server.all.addAll([note(1), note(2), note(3, severity: 'critical')]);
      final c = center();
      await c.refresh();
      spoken.clear();

      reachable = 'h2.example.test';
      HostResolver.invalidate();
      await c.refresh();
      expect(c.items.map((n) => n.id), [3, 2, 1]);
      expect(spoken, isEmpty); // announced for h1 under the same id
      c.dispose();
    });

    test('a critical notification is announced once, not on later pulls',
        () async {
      server.all.add(note(1, severity: 'critical'));
      final c = center();
      await c.refresh();
      expect(spoken.length, 1);
      expect(spoken.single, contains('Title 1'));
      await c.refresh();
      await c.refresh(full: true);
      expect(spoken.length, 1);
      c.dispose();
    });

    test('a critical entry already seen before startup is not announced again',
        () async {
      server.all.add(note(1, severity: 'critical'));
      await const NotificationStore().saveLastSeenId('h1', 1);
      final c = center();
      await c.refresh();
      expect(spoken, isEmpty);
      expect(c.items.length, 1);
      c.dispose();
    });

    test('info and warning entries are never announced', () async {
      server.all.addAll([note(1), note(2, severity: 'warning')]);
      final c = center();
      await c.refresh();
      expect(spoken, isEmpty);
      c.dispose();
    });

    test('404 hides the feature, a resume tries again', () async {
      server.status = 404;
      final c = center();
      await c.refresh();
      expect(c.available, isFalse);
      server.status = 200;
      server.all.add(note(1));
      c.resumed();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.available, isTrue);
      expect(c.unreadCount, 1);
      c.dispose();
    });
  });
}

class _Empty implements SecretStore {
  const _Empty();
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}
