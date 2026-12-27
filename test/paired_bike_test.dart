import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/paired_bike.dart';
import 'package:vehicle_mobile/ui/live_screen.dart';
import 'package:vehicle_mobile/ui/settings/paired_bike_section.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

const _bike = '02:00:00:00:AB:CD';
const _other = '02:00:00:00:12:34';

BikeMatch _match(String id, String name, String? pairedId) => matchBike(
      id: id,
      name: name,
      namePrefix: BleService.targetDeviceNamePrefix,
      pairedId: pairedId,
    );

class _OtherBikeOnly extends BleService {
  @override
  bool get otherBikeSeen => true;

  @override
  Future<void> connectToBike() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('matchBike', () {
    const name = '${BleService.targetDeviceNamePrefix}-Telemetry';

    test('before a pairing the name decides', () {
      expect(_match(_bike, name, null), BikeMatch.connect);
      expect(_match(_bike, 'Headset', null), BikeMatch.ignore);
    });

    test('after a pairing a device with the same name is not connected', () {
      expect(_match(_other, name, _bike), BikeMatch.otherBike);
      expect(_match(_other, 'Headset', _bike), BikeMatch.ignore);
    });

    test('the paired bike matches by id, even with no name yet', () {
      expect(_match(_bike, '', _bike), BikeMatch.connect);
      expect(_match(_bike.toLowerCase(), name, _bike), BikeMatch.connect);
    });
  });

  test('the store remembers one bike and forgets it', () async {
    const store = PairedBikeStore();
    expect(await store.load(), isNull);
    await store.save(_other);
    await store.save(_bike);
    expect(await store.load(), _bike);
    await store.forget();
    expect(await store.load(), isNull);
  });

  testWidgets('Settings shows the paired bike until it is forgotten',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(body: PairedBikeSection())));
    await tester.pumpAndSettle();
    expect(find.text('Forget this bike'), findsNothing);

    // Paired on another tab while Settings stays open.
    await const PairedBikeStore().save(_bike);
    await tester.pumpAndSettle();
    expect(find.text('Bike ending in ABCD'), findsOneWidget);
    expect(find.textContaining(_bike), findsNothing);

    await tester.tap(find.text('Forget this bike'));
    await tester.pumpAndSettle();
    expect(find.text('Bike ending in ABCD'), findsNothing);
    expect(await const PairedBikeStore().load(), isNull);
  });

  testWidgets('the live screen says why only another bike was found',
      (tester) async {
    final store = TelemetryStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: LiveScreen(
          store: store, bleService: _OtherBikeOnly(), onOpenRecord: () {}),
    ));
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pump(const Duration(seconds: 21));
    await tester.pump();
    expect(find.textContaining('another one is nearby'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
