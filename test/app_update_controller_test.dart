import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/services/app_update/apk_fetcher.dart';
import 'package:vehicle_mobile/services/app_update/app_update_client.dart';
import 'package:vehicle_mobile/services/app_update/app_update_controller.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';
import 'package:vehicle_mobile/services/authed_json_client.dart';

import 'support/app_update_fakes.dart';
import 'support/signed_in.dart';

Map<String, Object?> record({int code = 12}) => {
      'platform': 'android',
      'version_code': code,
      'version_name': '0.7.0',
      'sha256': 'a' * 64,
      'size': 1000,
      'notes': 'Fixes',
      'uploaded_utc': '2026-12-05T10:00:00Z',
      'download_path': '/app-releases/android/$code.apk',
    };

void main() {
  late FakePort port;
  late FakeFetcher fetcher;
  late ValueNotifier<bool> moving;
  late http.Response Function(http.Request) server;
  var latestCalls = 0;
  late AppUpdateController controller;

  setUp(() {
    port = FakePort();
    fetcher = FakeFetcher();
    moving = ValueNotifier(false);
    latestCalls = 0;
    server = (_) => http.Response(jsonEncode(record()), 200);
    final client = AppUpdateClient(
        transport: AuthedJsonClient(
      httpClient: MockClient((r) async {
        latestCalls++;
        return server(r);
      }),
      connectTimeout: const Duration(seconds: 1),
      totalTimeout: const Duration(seconds: 2),
    ));
    controller = AppUpdateController(
      port: port,
      fetcher: fetcher,
      client: client,
      settingsStore: signedInStore(),
      interval: const Duration(hours: 6),
    )..movingSource = moving;
  });

  tearDown(() => controller.dispose());

  test('start reads the installed code and offers a newer release', () async {
    await controller.start();
    expect(controller.installedVersionCode, 7);
    final s = controller.state;
    expect(s, isA<AppUpdateAvailable>());
    expect((s as AppUpdateAvailable).release.versionCode, 12);
    expect(controller.indicatorVisible, isTrue);
  });

  test('same or older release and 404 are up to date', () async {
    server = (_) => http.Response(jsonEncode(record(code: 7)), 200);
    await controller.check(manual: true);
    expect((controller.state as AppUpdateIdle).upToDate, isTrue);
    server = (_) => http.Response('{"detail":"no release"}', 404);
    await controller.check(manual: true);
    expect((controller.state as AppUpdateIdle).upToDate, isTrue);
    server = (_) => http.Response('{"detail":"Not Found"}', 404);
    await controller.check(manual: true);
    expect((controller.state as AppUpdateIdle).upToDate, isTrue);
    expect(controller.indicatorVisible, isFalse);
  });

  test('an automatic check fails quietly, a manual one shows the error',
      () async {
    server = (_) => http.Response('boom', 500);
    await controller.check();
    expect(controller.state, isA<AppUpdateIdle>());
    await controller.check(manual: true);
    expect(
        (controller.state as AppUpdateError).failure, AppUpdateFailure.server);
  });

  test('a failed automatic check keeps an offer that was already shown',
      () async {
    await controller.check();
    expect(controller.state, isA<AppUpdateAvailable>());
    server = (_) => http.Response('boom', 500);
    await controller.check();
    expect(controller.state, isA<AppUpdateAvailable>());
  });

  test('update downloads, verifies, then hands the file to the installer',
      () async {
    await controller.check();
    final seen = <Type>[];
    controller.addListener(() => seen.add(controller.state.runtimeType));
    await controller.startUpdate();
    expect(
        seen,
        containsAllInOrder([
          AppUpdateDownloading,
          AppUpdateVerifying,
          AppUpdateReadyToInstall,
        ]));
    expect(fetcher.calls, ['download', 'verify']);
    expect(port.calls, ['canInstall', 'install:/cache/12.apk']);
    expect(controller.state, isA<AppUpdateReadyToInstall>());
  });

  test('a second tap or a check during the start does not run twice',
      () async {
    await controller.check();
    final first = controller.startUpdate();
    final second = controller.startUpdate();
    final check = controller.check();
    await Future.wait([first, second, check]);
    expect(fetcher.calls, ['download', 'verify']);
    expect(port.calls.where((c) => c.startsWith('install:')), hasLength(1));
    expect(latestCalls, 1);
    expect(controller.state, isA<AppUpdateReadyToInstall>());
  });

  test('SHA mismatch rejects, nothing is installed', () async {
    fetcher.verdict = ApkVerdict.hashMismatch;
    await controller.check();
    await controller.startUpdate();
    final s = controller.state as AppUpdateError;
    expect(s.failure, AppUpdateFailure.hashMismatch);
    expect(port.calls.where((c) => c.startsWith('install')), isEmpty);
  });

  test('size mismatch rejects, nothing is installed', () async {
    fetcher.verdict = ApkVerdict.sizeMismatch;
    await controller.check();
    await controller.startUpdate();
    expect((controller.state as AppUpdateError).failure,
        AppUpdateFailure.sizeMismatch);
    expect(port.calls.where((c) => c.startsWith('install')), isEmpty);
  });

  test('a download failure is reported with its cause and can be retried',
      () async {
    fetcher.result = const ApkFetchResult.failed(ApkFetchError.unreachable);
    await controller.check();
    await controller.startUpdate();
    expect((controller.state as AppUpdateError).failure,
        AppUpdateFailure.unreachable);
    fetcher.result = const ApkFetchResult.file('/cache/12.apk');
    await controller.startUpdate();
    expect(controller.state, isA<AppUpdateReadyToInstall>());
  });

  test('without the install permission nothing is downloaded', () async {
    port.allowed = false;
    await controller.check();
    await controller.startUpdate();
    expect(controller.state, isA<AppUpdateNeedsPermission>());
    expect(fetcher.calls, isEmpty);
    expect(await controller.openInstallSettings(), isTrue);
    expect(port.calls, contains('openInstallSettings'));

    // The user allows it in the system settings and returns to the app.
    port.allowed = true;
    controller.setForeground(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.state, isA<AppUpdateAvailable>());
    await controller.startUpdate();
    expect(controller.state, isA<AppUpdateReadyToInstall>());
  });

  test('a failed install start deletes the file and reports it', () async {
    port.installResult = const InstallStart(error: 'boom');
    await controller.check();
    await controller.startUpdate();
    expect((controller.state as AppUpdateError).failure,
        AppUpdateFailure.installFailed);
    expect(fetcher.calls, contains('delete:/cache/12.apk'));
  });

  test('dismissing the system dialog returns to the offer', () async {
    await controller.start();
    await controller.startUpdate();
    port.push(const InstallStatus(code: InstallStatus.pendingUserAction));
    await Future<void>.delayed(Duration.zero);
    expect(controller.state, isA<AppUpdateReadyToInstall>());
    port.push(const InstallStatus(code: InstallStatus.failureAborted));
    await Future<void>.delayed(Duration.zero);
    expect(controller.state, isA<AppUpdateAvailable>());
  });

  test('riding defers the check and hides the offer until the bike stops',
      () async {
    moving.value = true;
    await controller.check();
    expect(latestCalls, 0);
    expect(controller.state, isA<AppUpdateIdle>());
    moving.value = false;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(latestCalls, 1);
    expect(controller.state, isA<AppUpdateAvailable>());
  });

  test('riding hides the indicator and refuses to start an update', () async {
    await controller.check();
    expect(controller.indicatorVisible, isTrue);
    moving.value = true;
    expect(controller.indicatorVisible, isFalse);
    await controller.startUpdate();
    expect(fetcher.calls, isEmpty);
    expect(controller.state, isA<AppUpdateAvailable>());
    moving.value = false;
    expect(controller.indicatorVisible, isTrue);
  });

  test('a ride that starts during the download holds the install dialog back',
      () async {
    await controller.check();
    controller.addListener(() {
      if (controller.state is AppUpdateVerifying) moving.value = true;
    });
    final update = controller.startUpdate();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fetcher.calls, ['download', 'verify']);
    expect(port.calls.where((c) => c.startsWith('install')), isEmpty);

    // The shell goes away and comes back during the ride (sign-out).
    controller.movingSource = null;
    controller.movingSource = moving;
    await Future<void>.delayed(Duration.zero);
    expect(port.calls.where((c) => c.startsWith('install')), isEmpty);

    moving.value = false;
    await update;
    expect(port.calls.last, 'install:/cache/12.apk');
    expect(controller.state, isA<AppUpdateReadyToInstall>());
  });

  test('foreground resume checks again only when the interval has passed',
      () async {
    var now = DateTime(2026, 12, 5, 8);
    final c = AppUpdateController(
      port: port,
      fetcher: fetcher,
      client: AppUpdateClient(
          transport: AuthedJsonClient(
        httpClient: MockClient((r) async {
          latestCalls++;
          return server(r);
        }),
        connectTimeout: const Duration(seconds: 1),
        totalTimeout: const Duration(seconds: 2),
      )),
      settingsStore: signedInStore(),
      now: () => now,
    );
    addTearDown(c.dispose);
    await c.start();
    expect(latestCalls, 1);
    now = now.add(const Duration(hours: 1));
    c.setForeground(false);
    c.setForeground(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(latestCalls, 1);
    now = now.add(const Duration(hours: 6));
    c.setForeground(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(latestCalls, 2);
  });

  test('no server token means no request', () async {
    final c = AppUpdateController(
      port: port,
      fetcher: fetcher,
      client: AppUpdateClient(
          transport: AuthedJsonClient(
        httpClient: MockClient((r) async {
          latestCalls++;
          return server(r);
        }),
        connectTimeout: const Duration(seconds: 1),
        totalTimeout: const Duration(seconds: 2),
      )),
      settingsStore: signedInStore(token: ''),
    );
    addTearDown(c.dispose);
    await c.check(manual: true);
    expect(latestCalls, 0);
    expect(c.state, isA<AppUpdateIdle>());
  });
}
