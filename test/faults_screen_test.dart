import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/services/ride_client.dart';
import 'package:vehicle_mobile/ui/faults/faults_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

import 'support/signed_in.dart';

void main() {
  testWidgets('the catalog says that nothing was detected and names the cause',
      (tester) async {
    final client = RideClient(
        httpClient: MockClient((_) async => http.Response(
            jsonEncode({
              'entries': [
                {
                  'id': 'FUE-002',
                  'subsystem': 'fuel_air',
                  'root_cause': 'Clogged injector',
                  'rider_text': 'The engine may lose power.',
                  'advise_stop': true,
                },
                {'id': 'IGN-001'},
              ]
            }),
            200,
            headers: {'content-type': 'application/json'})));
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: FaultsScreen(settingsStore: signedInStore(), client: client)));
    await tester.pumpAndSettle();

    expect(find.textContaining('does not mean that one was detected'),
        findsOneWidget);
    expect(find.text('Clogged injector'), findsOneWidget);
    expect(find.text('FUE-002 · FUEL AIR'), findsOneWidget);
    expect(
        find.text('IGN-001'), findsOneWidget); // no cause: the id is the title
    expect(find.text('The engine may lose power.'), findsNothing);

    await tester.tap(find.text('Clogged injector'));
    await tester.pumpAndSettle();
    expect(find.text('The engine may lose power.'), findsOneWidget);
  });
}
