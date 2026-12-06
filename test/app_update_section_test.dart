import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/services/app_update/app_update_client.dart';
import 'package:vehicle_mobile/services/app_update/app_update_controller.dart';
import 'package:vehicle_mobile/services/authed_json_client.dart';
import 'package:vehicle_mobile/ui/settings/app_update_section.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

import 'support/app_update_fakes.dart';
import 'support/signed_in.dart';

const _body = '{"platform":"android","version_code":12,"version_name":"0.7.0",'
    '"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",'
    '"size":1000,"notes":"Fixes the thing","uploaded_utc":"2026-12-05T10:00:00Z",'
    '"download_path":"/app-releases/android/12.apk"}';

AppUpdateController make(FakePort port, ValueNotifier<bool> moving) =>
    AppUpdateController(
      port: port,
      fetcher: FakeFetcher(),
      client: AppUpdateClient(
          transport: AuthedJsonClient(
        httpClient: MockClient((r) async => http.Response(_body, 200)),
        connectTimeout: const Duration(seconds: 1),
        totalTimeout: const Duration(seconds: 2),
      )),
      settingsStore: signedInStore(),
    )..movingSource = moving;

Widget app(Widget child) => MaterialApp(
      theme: buildAppTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  testWidgets('without a version name only the build is shown',
      (tester) async {
    final port = FakePort()..name = null;
    final c = make(port, ValueNotifier(false));
    addTearDown(c.dispose);
    await tester.pumpWidget(app(AppUpdateSection(controller: c)));
    await tester.runAsync(() => c.start());
    await tester.pump();
    expect(find.text('Installed build 7'), findsOneWidget);
  });

  testWidgets('check, then the offer with notes and the Update button',
      (tester) async {
    final port = FakePort();
    final c = make(port, ValueNotifier(false));
    addTearDown(c.dispose);
    await tester.pumpWidget(app(AppUpdateSection(controller: c)));
    expect(find.text('Check for updates'), findsOneWidget);
    await tester.runAsync(() => c.start());
    await tester.pump();
    expect(find.text('Installed 0.6.0 (build 7)'), findsOneWidget);
    expect(find.text('Version 0.7.0 (build 12) is available'), findsOneWidget);
    expect(find.text('Fixes the thing'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    c.stop();
  });

  testWidgets('without the install permission the hint and button show',
      (tester) async {
    final port = FakePort()..allowed = false;
    final c = make(port, ValueNotifier(false));
    addTearDown(c.dispose);
    await tester.pumpWidget(app(AppUpdateSection(controller: c)));
    await tester.runAsync(() async {
      await c.check();
      await c.startUpdate();
    });
    await tester.pump();
    expect(find.textContaining('needs your permission once'), findsOneWidget);
    await tester.tap(find.text('Allow installs'));
    await tester.pump();
    expect(port.calls, contains('openInstallSettings'));
  });

  testWidgets('the shell indicator shows when stopped and hides when moving',
      (tester) async {
    final moving = ValueNotifier(false);
    final c = make(FakePort(), moving);
    addTearDown(c.dispose);
    var tapped = 0;
    await tester.pumpWidget(
        app(AppUpdateIndicator(controller: c, onTap: () => tapped++)));
    expect(find.text('Update available'), findsNothing);
    await tester.runAsync(() => c.check());
    await tester.pump();
    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Update available'));
    expect(tapped, 1);
    moving.value = true;
    await tester.pump();
    expect(find.text('Update available'), findsNothing);
  });
}
