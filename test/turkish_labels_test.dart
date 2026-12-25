import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/ride_client.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';
import 'package:vehicle_mobile/ui/faults/faults_screen.dart';
import 'package:vehicle_mobile/ui/rides/ride_history_screen.dart';
import 'package:vehicle_mobile/ui/signals_screen.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/readout_overlay.dart';

import 'support/signed_in.dart';

Widget _turkish(Widget home) => MaterialApp(
      theme: buildAppTheme(),
      locale: const Locale('tr'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    );

RideClient _client(Future<http.Response> Function() answer) =>
    RideClient(httpClient: MockClient((_) => answer()));

void main() {
  final l = lookupAppLocalizations(const Locale('tr'));

  testWidgets('the voice readout label keeps the dotted capital I',
      (tester) async {
    await tester.pumpWidget(_turkish(const Scaffold(
        body: ReadoutOverlay(
            readout: SignalReadout(
                label: 'Motor devri',
                valueText: '1500',
                unitText: 'rpm',
                live: true)))));
    expect(find.text('MOTOR DEVRİ'), findsOneWidget);
  });

  testWidgets('the signal kind keeps the dotted capital I', (tester) async {
    tester.view.physicalSize = const Size(800, 60000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = TelemetryStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(_turkish(SignalsScreen(store: store)));
    await tester.pump();
    final plain = l.sigKindDerivedClass('A');
    expect(plain, contains('i'));
    expect(find.text(plain.replaceAll('i', 'İ').toUpperCase()), findsWidgets);
    expect(find.text(plain.toUpperCase()), findsNothing);
  });

  testWidgets('an unreachable server is reported in the app language',
      (tester) async {
    for (final screen in [
      FaultsScreen(
          settingsStore: signedInStore(),
          client: _client(() async => throw const SocketException('down'))),
      RideHistoryScreen(
          settingsStore: signedInStore(),
          client: _client(() async => throw const SocketException('down'))),
    ]) {
      await tester.pumpWidget(_turkish(screen));
      await tester.pumpAndSettle();
      expect(find.text(l.logbookErrorUnreachable), findsOneWidget);
      expect(find.textContaining('network error'), findsNothing);
    }
  });

  testWidgets('the fault list names the other failures too', (tester) async {
    for (final (code, text) in [
      (401, l.logbookBringupUnauthorized),
      (500, l.logbookErrorFailed('HTTP 500')),
      (503, l.logbookErrorNotReady('server has no API token configured')),
    ]) {
      await tester.pumpWidget(_turkish(FaultsScreen(
          key: ValueKey(code),
          settingsStore: signedInStore(),
          client: _client(() async => http.Response('', code)))));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget, reason: '$code');
    }
  });
}
