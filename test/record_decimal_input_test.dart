import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/models/session_meta.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/ride_session_controller.dart';
import 'package:vehicle_mobile/ui/record_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Keeps the metadata of the form instead of recording.
class _FakeSession extends RideSessionController {
  _FakeSession() : super(bleService: BleService());

  SessionMeta? started;

  @override
  Future<SessionMeta> start(SessionMeta meta) async => started = meta;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => '/nonexistent');
  });

  testWidgets('a decimal comma is kept, an empty field stays empty',
      (tester) async {
    tester.view.physicalSize = const Size(500, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = _FakeSession();
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RecordScreen(bleService: BleService(), session: session),
    ));
    await tester.pump();
    final l = AppLocalizations.of(tester.element(find.byType(TabBar)));
    Future<void> type(String label, String text) =>
        tester.enterText(find.widgetWithText(TextField, label), text);
    await type(l.rideRecRiderWeight, '72,5');
    await type(l.rideRecAmbientTemp, '-3,5');
    await type(l.rideRecTireFront, '2.1');
    await tester.tap(find.text(l.rideRecStart));
    await tester.pump();

    final meta = session.started!;
    expect(meta.riderWeightKg, 72.5);
    expect(meta.ambientTempC, -3.5);
    expect(meta.tirePressureFrontBar, 2.1);
    expect(meta.extraLoadKg, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
