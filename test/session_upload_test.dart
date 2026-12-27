import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/models/host.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/network_info.dart';
import 'package:vehicle_mobile/services/session_upload.dart';
import 'package:vehicle_mobile/services/upload_client.dart';

class _FixedNetworkInfo implements NetworkInfo {
  _FixedNetworkInfo(this._value);
  final bool? _value;
  @override
  Future<bool?> get isOnWifi async => _value;
}

void main() {
  late Directory tempDir;
  late Directory sessionDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('session_upload_test_');
    sessionDir = Directory('${tempDir.path}/sessions/20260927-120000-ab12');
    await sessionDir.create(recursive: true);
    await File('${sessionDir.path}/meta.json')
        .writeAsString('{"session_id":"x"}');
    await File('${sessionDir.path}/telemetry.csv').writeAsString('a,b\n1,2\n');
    await File('${sessionDir.path}/events.csv').writeAsString('a,b\n1,2\n');
    await File('${sessionDir.path}/summary.json')
        .writeAsString('{"packet_count":1}');
    // upload.json must never end up in the archive, even if present.
    await File('${sessionDir.path}/upload.json')
        .writeAsString('{"state":"notUploaded"}');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('buildSessionArchiveBytes', () {
    test(
        'zips exactly the known session files that exist, and never upload.json',
        () async {
      final bytes = await buildSessionArchiveBytes(sessionDir);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();

      expect(
          names, {'meta.json', 'telemetry.csv', 'events.csv', 'summary.json'});
      expect(names.contains('upload.json'), isFalse);
      expect(names.contains('imu.csv'), isFalse); // not present on disk
    });

    test('includes imu.csv when present', () async {
      await File('${sessionDir.path}/imu.csv').writeAsString('a,b\n1,2\n');
      final bytes = await buildSessionArchiveBytes(sessionDir);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names.contains('imu.csv'), isTrue);
    });

    test('includes gps.csv when present', () async {
      await File('${sessionDir.path}/gps.csv').writeAsString('a,b\n1,2\n');
      final bytes = await buildSessionArchiveBytes(sessionDir);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names.contains('gps.csv'), isTrue);
    });

    test('includes signals.csv when present', () async {
      await File('${sessionDir.path}/signals.csv').writeAsString('a,b\n1,2\n');
      final bytes = await buildSessionArchiveBytes(sessionDir);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names.contains('signals.csv'), isTrue);
    });

    test('archived file contents round-trip byte-for-byte', () async {
      final bytes = await buildSessionArchiveBytes(sessionDir);
      final archive = ZipDecoder().decodeBytes(bytes);
      final meta = archive.files.firstWhere((f) => f.name == 'meta.json');
      expect(utf8.decode(meta.content as List<int>), '{"session_id":"x"}');
    });
  });

  group('SessionUploader', () {
    test(
        'readStatus returns notUploaded when no upload.json-equivalent state has been written yet',
        () async {
      // Overwrite the pre-seeded upload.json from setUp with nothing written
      // by the uploader itself -- readStatus should still parse it fine.
      final uploader =
          SessionUploader(documentsDirProvider: () async => tempDir);
      final status = await uploader.readStatus('20260927-120000-ab12');
      expect(status.state, SessionUploadState.notUploaded);
    });

    test('a successful upload (201) is persisted as uploaded with a timestamp',
        () async {
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(
            httpClient: MockClient((_) async => http.Response('', 201))),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status = await uploader.upload('20260927-120000-ab12',
          const AppSettings(serverBaseUrl: 'https://s', apiToken: 't'));
      expect(status.state, SessionUploadState.uploaded);
      expect(status.uploadedAtUtc, isNotNull);

      final persisted = await uploader.readStatus('20260927-120000-ab12');
      expect(persisted.state, SessionUploadState.uploaded);
    });

    test('a failed repeat leaves the earlier upload recorded', () async {
      const id = '20260927-120000-ab12';
      const settings = AppSettings(serverBaseUrl: 'https://s', apiToken: 't');
      SessionUploader uploader({required bool wifi, int code = 201}) =>
          SessionUploader(
            documentsDirProvider: () async => tempDir,
            uploadClient: UploadClient(
                httpClient: MockClient((_) async => http.Response('', code))),
            networkInfo: _FixedNetworkInfo(wifi),
          );
      final first = await uploader(wifi: true).upload(id, settings);

      for (final next in [
        uploader(wifi: false),
        uploader(wifi: true, code: 503),
      ]) {
        final repeat = await next.upload(id, settings);
        expect(repeat.state, SessionUploadState.failed);
        final stored = await next.readStatus(id);
        expect(stored.state, SessionUploadState.uploaded);
        expect(stored.uploadedAtUtc, first.uploadedAtUtc);
      }
    });

    test('a file that cannot be read ends as failed, not as an exception',
        () async {
      const id = '20260927-120000-ab12';
      final broken = File('${sessionDir.path}/events.csv');
      await Process.run('chmod', ['000', broken.path]);
      addTearDown(() => Process.run('chmod', ['600', broken.path]));
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(
            httpClient: MockClient((_) async => http.Response('', 201))),
        networkInfo: _FixedNetworkInfo(true),
      );
      final status = await uploader.upload(
          id, const AppSettings(serverBaseUrl: 'https://s', apiToken: 't'));
      expect(status.state, SessionUploadState.failed);
      expect(status.reason, contains('could not prepare the upload'));
      expect((await uploader.readStatus(id)).reason, status.reason);
    });

    test('a 409 conflict is persisted as failed with the server message',
        () async {
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(
          httpClient: MockClient((_) async =>
              http.Response(jsonEncode({'message': 'content differs'}), 409)),
        ),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status = await uploader.upload('20260927-120000-ab12',
          const AppSettings(serverBaseUrl: 'https://s', apiToken: 't'));
      expect(status.state, SessionUploadState.failed);
      expect(status.reason, contains('content differs'));
    });

    test(
        'an "uploading" state left on disk by a killed app reads as failed, so a retry is offered',
        () async {
      await File('${sessionDir.path}/upload.json')
          .writeAsString('{"state":"uploading"}');
      final uploader =
          SessionUploader(documentsDirProvider: () async => tempDir);
      final status = await uploader.readStatus('20260927-120000-ab12');
      expect(status.state, SessionUploadState.failed);
      expect(status.reason, contains('interrupted'));
    });

    test(
        'readStatus keeps "uploading" while the upload is still running in this process',
        () async {
      final answer = Completer<http.Response>();
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient:
            UploadClient(httpClient: MockClient((_) => answer.future)),
        networkInfo: _FixedNetworkInfo(true),
      );

      final pending = uploader.upload('20260927-120000-ab12',
          const AppSettings(serverBaseUrl: 'https://s', apiToken: 't'));
      while ((await uploader.readStatus('20260927-120000-ab12')).state !=
          SessionUploadState.uploading) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      answer.complete(http.Response('', 201));
      expect((await pending).state, SessionUploadState.uploaded);
      expect((await uploader.readStatus('20260927-120000-ab12')).state,
          SessionUploadState.uploaded);
    });

    test('no server configured fails without making a network call', () async {
      var called = false;
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(httpClient: MockClient((_) async {
          called = true;
          return http.Response('', 201);
        })),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status =
          await uploader.upload('20260927-120000-ab12', const AppSettings());
      expect(status.state, SessionUploadState.failed);
      expect(called, isFalse);
    });

    test('Wi-Fi-only setting blocks upload when known to be off Wi-Fi',
        () async {
      var called = false;
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(httpClient: MockClient((_) async {
          called = true;
          return http.Response('', 201);
        })),
        networkInfo: _FixedNetworkInfo(false),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'https://s', apiToken: 't', uploadOnlyOnWifi: true),
      );
      expect(status.state, SessionUploadState.failed);
      expect(called, isFalse);
    });

    test('Wi-Fi-only setting blocks upload when Wi-Fi state is unknown',
        () async {
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(
            httpClient: MockClient((_) async => http.Response('', 201))),
        networkInfo: _FixedNetworkInfo(null),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'https://s', apiToken: 't', uploadOnlyOnWifi: true),
      );
      expect(status.state, SessionUploadState.failed);
    });

    test(
        'an unknown Wi-Fi state is allowed through when the Wi-Fi-only setting is off',
        () async {
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(
            httpClient: MockClient((_) async => http.Response('', 201))),
        networkInfo: _FixedNetworkInfo(null),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'https://s', apiToken: 't', uploadOnlyOnWifi: false),
      );
      expect(status.state, SessionUploadState.uploaded);
    });

    test(
        'a session with gps.csv is never sent to a server that is not local (D-063)',
        () async {
      await File('${sessionDir.path}/gps.csv').writeAsString('a,b\n1,2\n');
      var called = false;
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(httpClient: MockClient((_) async {
          called = true;
          return http.Response('', 201);
        })),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'https://vehicle.example.com', apiToken: 't'),
      );
      expect(status.state, SessionUploadState.failed);
      expect(status.reason, contains('D-063'));
      expect(called, isFalse);
      expect((await uploader.readStatus('20260927-120000-ab12')).state,
          SessionUploadState.failed);
    });

    test('a session with gps.csv uploads to a local server, gps.csv included',
        () async {
      await File('${sessionDir.path}/gps.csv').writeAsString('a,b\n1,2\n');
      String? body;
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(httpClient: MockClient((request) async {
          body = latin1.decode(request.bodyBytes);
          return http.Response('', 201);
        })),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'http://192.168.1.20:8000', apiToken: 't'),
      );
      expect(status.state, SessionUploadState.uploaded);
      expect(body, contains('gps.csv'));
    });

    test(
        'a session with signals.csv (no gps.csv) uploads to a non-local server: engine data only, no D-063 block',
        () async {
      await File('${sessionDir.path}/signals.csv').writeAsString('a,b\n1,2\n');
      String? body;
      final uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        uploadClient: UploadClient(httpClient: MockClient((request) async {
          body = latin1.decode(request.bodyBytes);
          return http.Response('', 201);
        })),
        networkInfo: _FixedNetworkInfo(true),
      );

      final status = await uploader.upload(
        '20260927-120000-ab12',
        const AppSettings(
            serverBaseUrl: 'https://vehicle.example.com', apiToken: 't'),
      );
      expect(status.state, SessionUploadState.uploaded);
      expect(body, contains('signals.csv'));
    });
  });

  group('isLocalServerUrl', () {
    test('accepts the phone, the LAN and mDNS names', () {
      for (final url in [
        'http://localhost:8000',
        'http://127.0.0.1:8000',
        'http://[::1]:8000',
        'http://10.0.2.2:8000',
        'http://172.16.0.5',
        'http://172.31.255.1',
        'https://192.168.1.20:8443',
        'http://169.254.10.1',
        'http://[fe80::1]:8000',
        'http://[fd12:3456::1]:8000',
        'http://vehicle-laptop.local:8000',
      ]) {
        expect(isLocalServerUrl(url), isTrue, reason: url);
      }
    });

    test('rejects public hosts, names and malformed input', () {
      for (final url in [
        'https://vehicle.example.com',
        'http://8.8.8.8',
        'http://172.32.0.1',
        'http://192.169.1.1',
        'http://[2001:db8::1]',
        'http://vehicle-laptop',
        'not a url',
        '',
        null,
      ]) {
        expect(isLocalServerUrl(url), isFalse, reason: url);
      }
    });
  });

  group('AppSettingsStore', () {
    // shared_preferences needs its platform channel mocked; the widget test
    // binding used by flutter_test provides a working in-memory default for
    // it in recent versions, so a plain round-trip works here.
    test(
        'loads the active host, keeps the token out of shared_preferences, saves the Wi-Fi switch',
        () async {
      SharedPreferences.setMockInitialValues({});
      final secrets = _MemorySecretStore();
      final store = AppSettingsStore(secrets: secrets);
      expect((await store.load()).isServerConfigured, isFalse);

      await store.hosts.saveHosts(
          const [Host(id: 'h1', name: 'Bike', baseUrl: 'https://s')]);
      await store.hosts.writeToken('h1', 'tok');
      await store.save(const AppSettings(uploadOnlyOnWifi: false));
      final loaded = await store.load();
      expect(loaded.serverBaseUrl, 'https://s');
      expect(loaded.apiToken, 'tok');
      expect(loaded.hostId, 'h1');
      expect(loaded.uploadOnlyOnWifi, isFalse);
      expect(loaded.isServerConfigured, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings.api_token'), isNull);
      expect(prefs.getString('hosts.v1'), isNot(contains('tok')));
      expect(secrets.values['host.h1.token'], 'tok');
    });

    test('moves a token saved by an older build into the first host', () async {
      SharedPreferences.setMockInitialValues({
        'settings.server_base_url': 'https://old.example.com',
        'settings.api_token': 'old',
      });
      final secrets = _MemorySecretStore();
      final loaded = await AppSettingsStore(secrets: secrets).load();
      expect(loaded.serverBaseUrl, 'https://old.example.com');
      expect(loaded.apiToken, 'old');
      expect(secrets.values['host.primary.token'], 'old');
      expect(secrets.values.containsKey('settings.api_token'), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings.api_token'), isNull);
      expect(prefs.getString('settings.server_base_url'), isNull);
    });

    test('flags plain http to a remote host only', () {
      expect(isCleartextRemoteUrl('http://192.168.1.20:8000'), isTrue);
      expect(isCleartextRemoteUrl('https://vehicle.example.com'), isFalse);
      expect(isCleartextRemoteUrl('http://localhost:8000'), isFalse);
      expect(isCleartextRemoteUrl(null), isFalse);
      expect(
          const AppSettings(serverBaseUrl: 'http://10.0.0.5')
              .sendsTokenInCleartext,
          isTrue);
    });
  });
}

class _MemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}
