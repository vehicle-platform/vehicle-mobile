import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/models/gps_block.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/ui/record_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

class _FailedGpsBle extends BleService {
  _FailedGpsBle(this.failure);

  final GpsLinkFailure? failure;

  @override
  GpsLinkStatus get gpsLinkStatus => GpsLinkStatus(GpsLinkState.failed, reason: 'x', failure: failure);
}

void main() {
  test('the failure tells an unknown phone from a lost bond (D-157)', () {
    expect(GpsLinkFailure.of(bondedBefore: false, bondedNow: false), GpsLinkFailure.notPaired);
    expect(GpsLinkFailure.of(bondedBefore: true, bondedNow: false), GpsLinkFailure.savedPairingFailed);
    expect(GpsLinkFailure.of(bondedBefore: false, bondedNow: true), GpsLinkFailure.other);
    // iOS does not report the bond state
    expect(GpsLinkFailure.of(bondedBefore: null, bondedNow: false), GpsLinkFailure.notPaired);
  });

  const hints = {
    GpsLinkFailure.notPaired: 'phone not paired with the bike',
    GpsLinkFailure.savedPairingFailed: 'the saved pairing did not work',
    GpsLinkFailure.other: 'paired, but the data could not be started',
    null: 'phone not paired with the bike',
  };
  for (final MapEntry(key: failure, value: text) in hints.entries) {
    testWidgets('the record screen says what to do: ${failure?.name}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tmp = Directory.systemTemp.createTempSync('pairing_hint_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => tmp.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RecordScreen(bleService: _FailedGpsBle(failure), initiallyConnected: true),
      ));
      await tester.pump();
      expect(find.textContaining(text), findsOneWidget);
    });
  }
}
