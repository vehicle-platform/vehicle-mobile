import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/voice/intercom_audio.dart';
import 'package:vehicle_mobile/services/voice/voice_controller.dart';
import 'package:vehicle_mobile/ui/assistant/assistant_screen.dart';
import 'package:vehicle_mobile/ui/garage/garage_screen.dart';
import 'package:vehicle_mobile/ui/live_screen.dart';
import 'package:vehicle_mobile/ui/rides/ride_history_screen.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

import 'live_diagnostics_screen_test.dart' show packet;
import 'support/fake_voice.dart';
import 'support/signed_in.dart';

const _sizes = {
  'portrait 390x844': Size(390, 844),
  'landscape 844x390': Size(844, 390),
  'tablet 1024x768': Size(1024, 768),
};

Widget _host(Widget child, double scale) => MaterialApp(
      theme: buildAppTheme(),
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: c!,
      ),
      home: child,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final scale in [1.0, 2.0]) {
    for (final e in _sizes.entries) {
      final name = '${e.key}, text scale $scale';

      testWidgets('Ride live view: $name', (tester) async {
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = TelemetryStore();
        addTearDown(store.dispose);
        store.updateConnection(true, deviceName: 'Test-Bike');
        store.updateTelemetry(packet());
        await tester.pumpWidget(_host(
            LiveScreen(store: store, bleService: BleService(), onOpenRecord: () {}),
            scale));
        expect(tester.takeException(), isNull);
        expect(find.text('62'), findsOneWidget);
        if (e.key.startsWith('landscape') && scale == 1.0) {
          // Speed on the left (under 45 % of the width), rev bar to its right.
          final speed = tester.getRect(find.text('62'));
          expect(speed.right, lessThan(844 * 0.45));
          expect(tester.getRect(find.byKey(const ValueKey('live-mark-button'))).left,
              greaterThan(speed.right));
        }
      });

      testWidgets('Logbook: $name', (tester) async {
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
            _host(RideHistoryScreen(settingsStore: signedInStore()), scale));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });

      testWidgets('Garage: $name', (tester) async {
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
            _host(GarageScreen(settingsStore: signedInStore()), scale));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });

      testWidgets('Kanthaka: $name', (tester) async {
        tester.view.physicalSize = e.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final voice = VoiceController(
          recognizer: FakeRecognizer(),
          output: FakeOutput()..instant = true,
          intercom: IntercomAudio(supported: false),
        );
        await tester.pumpWidget(_host(
            AssistantScreen(settingsStore: signedInStore(), voice: voice), scale));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
