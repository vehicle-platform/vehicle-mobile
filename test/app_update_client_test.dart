import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/services/app_update/app_release.dart';
import 'package:vehicle_mobile/services/app_update/app_update_client.dart';
import 'package:vehicle_mobile/services/authed_json_client.dart';

const _base = 'https://vehicle.example.test';
final _hash = 'a' * 64;

Map<String, Object?> record({int code = 12, String? notes = 'Fixes'}) => {
      'platform': 'android',
      'version_code': code,
      'version_name': '0.7.0',
      'sha256': _hash,
      'size': 1000,
      'notes': notes,
      'uploaded_utc': '2026-12-05T10:00:00Z',
      'download_path': '/app-releases/android/$code.apk',
    };

AppUpdateClient clientFor(http.Response Function(http.Request) handler,
        {void Function(http.Request)? seen}) =>
    AppUpdateClient(
        transport: AuthedJsonClient(
      httpClient: MockClient((r) async {
        seen?.call(r);
        return handler(r);
      }),
      connectTimeout: const Duration(seconds: 1),
      totalTimeout: const Duration(seconds: 2),
    ));

http.Response json(int status, Object body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

void main() {
  test('200 parses the record and sends the bearer token to latest', () async {
    late http.Request req;
    final client = clientFor((r) => json(200, record()), seen: (r) => req = r);
    final r = await client.latest(baseUrl: _base, token: 'tok');
    expect(r.outcome, AppUpdateLookup.release);
    expect(r.release!.versionCode, 12);
    expect(r.release!.versionName, '0.7.0');
    expect(r.release!.size, 1000);
    expect(r.release!.notes, 'Fixes');
    expect(r.release!.downloadPath, '/app-releases/android/12.apk');
    expect(req.url.path, '/app-releases/android/latest');
    expect(req.headers['Authorization'], 'Bearer tok');
  });

  test('404 "no release" means no update', () async {
    final client = clientFor((r) => json(404, {'detail': 'no release'}));
    final r = await client.latest(baseUrl: _base, token: 'tok');
    expect(r.outcome, AppUpdateLookup.noRelease);
  });

  test('FastAPI 404 "Not Found" of an older server means no update', () async {
    final client = clientFor((r) => json(404, {'detail': 'Not Found'}));
    final r = await client.latest(baseUrl: _base, token: 'tok');
    expect(r.outcome, AppUpdateLookup.noRelease);
  });

  test('malformed bodies are a failure, not a release', () async {
    for (final body in <Object>[
      {'platform': 'android'},
      {...record(), 'sha256': 'xyz'},
      {...record(), 'version_code': 'twelve'},
      {...record(), 'download_path': 'https://evil.example/app.apk'},
      {...record(), 'download_path': '/other/12.apk'},
      [1, 2],
    ]) {
      final client = clientFor((r) => json(200, body));
      final r = await client.latest(baseUrl: _base, token: 'tok');
      expect(r.outcome, AppUpdateLookup.failed, reason: '$body');
      expect(r.release, isNull);
    }
    final notJson = clientFor((r) => http.Response('<html>', 200));
    expect((await notJson.latest(baseUrl: _base, token: 't')).outcome,
        AppUpdateLookup.failed);
  });

  test('401, 500 and a refused plain-http token send are mapped', () async {
    expect(
        (await clientFor((r) => json(401, {'detail': 'x'}))
                .latest(baseUrl: _base, token: 't'))
            .outcome,
        AppUpdateLookup.unauthorized);
    expect(
        (await clientFor((r) => json(500, {'detail': 'x'}))
                .latest(baseUrl: _base, token: 't'))
            .outcome,
        AppUpdateLookup.failed);
    expect(
        (await clientFor((r) => json(200, record()))
                .latest(baseUrl: 'http://vehicle.example.test', token: 't'))
            .outcome,
        AppUpdateLookup.failed);
  });

  test('a network error is unreachable', () async {
    final client = AppUpdateClient(
        transport: AuthedJsonClient(
      httpClient: MockClient((r) async => throw http.ClientException('down')),
      connectTimeout: const Duration(seconds: 1),
      totalTimeout: const Duration(seconds: 2),
    ));
    final r = await client.latest(baseUrl: _base, token: 't');
    expect(r.outcome, AppUpdateLookup.unreachable);
  });

  test('version compare: only a higher code is newer, unknown never is', () {
    final release = AppRelease.tryParse(record(code: 12))!;
    expect(release.isNewerThan(7), isTrue);
    expect(release.isNewerThan(11), isTrue);
    expect(release.isNewerThan(12), isFalse);
    expect(release.isNewerThan(13), isFalse);
    expect(release.isNewerThan(-1), isFalse);
  });

  test('blank notes become null and the hash is lower-cased', () {
    final r =
        AppRelease.tryParse({...record(notes: '  '), 'sha256': 'A' * 64})!;
    expect(r.notes, isNull);
    expect(r.sha256, 'a' * 64);
  });
}
