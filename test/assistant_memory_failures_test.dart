import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/services/conversations_client.dart';
import 'package:vehicle_mobile/ui/settings/assistant_memory_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

const _fact = ValueKey('memory-fact-tyre');
const _deleteFailed = 'Could not delete. The saved facts are unchanged.';

/// Opens the screen with one fact; every change is answered with [status].
Future<void> _open(WidgetTester tester, int status) async {
  final client = ConversationsClient(httpClient: MockClient((req) async {
    if (req.method != 'GET') return http.Response('{}', status);
    return http.Response(
        jsonEncode({
          'facts': [
            {
              'key': 'tyre',
              'value': '2.2 bar',
              'updated': '2026-12-01T10:00:00Z',
            },
          ],
        }),
        200);
  }));
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: AssistantMemoryScreen(
        baseUrl: 'https://vehicle.example.test', token: 't', client: client),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(_fact), findsOneWidget);
}

void main() {
  testWidgets('a failed edit is reported and the old value stays',
      (tester) async {
    await _open(tester, 500);
    await tester.tap(find.byKey(const ValueKey('memory-edit-tyre')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('memory-edit-field')), '2.4 bar');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save the change. The fact is unchanged.'),
        findsOneWidget);
    expect(find.text('2.2 bar'), findsOneWidget);
  });

  testWidgets('a failed delete is reported', (tester) async {
    await _open(tester, 500);
    await tester.tap(find.byKey(const ValueKey('memory-delete-tyre')));
    await tester.pumpAndSettle();
    expect(find.text(_deleteFailed), findsOneWidget);
    expect(find.byKey(_fact), findsOneWidget);
  });

  testWidgets('a fact that is already gone on the server leaves the list',
      (tester) async {
    await _open(tester, 404);
    await tester.tap(find.byKey(const ValueKey('memory-delete-tyre')));
    await tester.pumpAndSettle();
    expect(find.text(_deleteFailed), findsNothing);
    expect(find.byKey(_fact), findsNothing);
  });

  testWidgets('a failed "delete all" is reported', (tester) async {
    await _open(tester, 500);
    await tester.tap(find.byKey(const ValueKey('memory-delete-all-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text(_deleteFailed), findsOneWidget);
    expect(find.byKey(_fact), findsOneWidget);
  });
}
