import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_defs/vehicle_defs.dart';
import 'package:vehicle_mobile/models/gps_block.dart';
import 'package:vehicle_mobile/ui/telemetry/all_signals.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';

void main() {
  final all = AllSignals.from(SignalSnapshot.empty());

  test('the rows equal the generated catalogs', () {
    expect(all.rows.length, vehicleCatalogEntries.length);
    // 87 DIDs of the signal catalog + the identification DIDs + sensors + derived.
    final kinds = {
      for (final k in VehicleSignalKind.values)
        k: all.rows.where((r) => r.entry.kind == k).length
    };
    expect(kinds[VehicleSignalKind.did],
        vehicleSignalCatalog.length + vehicleIdentificationCatalog.length);
    expect({
      for (final e in vehicleCatalogEntries) e.name
    }, {
      ...vehicleSignalCatalog.map((s) => s.name),
      ...vehicleIdentificationCatalog.map((s) => s.name),
      ...vehicleCatalogEntries
          .where((e) => e.kind != VehicleSignalKind.did)
          .map((e) => e.name),
    });
    expect(vehicleCatalogEntries.map((e) => e.name).toSet().length,
        vehicleCatalogEntries.length);
  });

  test('every row is in exactly one category group, in taxonomy order', () {
    final groups = all.groups();
    expect(groups.fold<int>(0, (n, g) => n + g.rows.length), all.rows.length);
    final order = vehicleSignalCategories.map((c) => c.id).toList();
    expect(groups.map((g) => g.category.id).toList(),
        order); // every category is used
    for (final g in groups) {
      expect(g.rows.every((r) => r.entry.category == g.category.id), isTrue);
    }
    expect(vehicleSignalGroups, order);
  });

  test('kind and category filters', () {
    int count(SignalKindFilter k, {String? category}) => all
        .groups(kind: k, category: category)
        .fold<int>(0, (n, g) => n + g.rows.length);
    final polled = vehicleSignalCatalog.where((s) => s.isPolled).length;
    expect(count(SignalKindFilter.polled), polled);
    expect(
        count(SignalKindFilter.candidates),
        vehicleSignalCatalog.length -
            polled +
            vehicleIdentificationCatalog.length);
    expect(
        count(SignalKindFilter.sensors),
        vehicleCatalogEntries
            .where((e) => e.kind == VehicleSignalKind.sensor)
            .length);
    expect(
        count(SignalKindFilter.derived),
        vehicleCatalogEntries
            .where((e) => e.kind == VehicleSignalKind.derived)
            .length);
    expect(count(SignalKindFilter.all, category: 'gps'),
        vehicleCatalogEntries.where((e) => e.category == 'gps').length);
    expect(all.groups(category: 'gps').single.category.id, 'gps');
    expect(count(SignalKindFilter.derived, category: 'engine'), greaterThan(0));
  });

  test('source hint: server for class C and D, rt-core otherwise', () {
    for (final r in all.rows) {
      final server = r.entry.signalClass == 'C' || r.entry.signalClass == 'D';
      expect(r.source, server ? SignalSource.server : SignalSource.rtCore,
          reason: r.entry.name);
    }
  });

  test('a GPS block gives the GPS sensors a live value; the others stay empty',
      () {
    const gps = GpsBlock(
      version: 1,
      seq: 0,
      deviceTimeMs: 0,
      groundSpeed: 5000,
      headingOfMotion: 9000000,
      speedAccuracy: 100,
      headingAccuracy: 100,
      fixType: 3,
      numSv: 9,
      flags: 1,
    );
    final live =
        AllSignals.from(SignalSnapshot.empty(), gps: gps, connected: true);
    final speed =
        live.rows.firstWhere((r) => r.entry.name == 'gps_ground_speed');
    expect(speed.isLive, isTrue);
    expect(speed.valueText, isNot(noValueText));
    expect(live.rows.firstWhere((r) => r.entry.name == 'imu_accel_x').valueText,
        noValueText);
    final off = AllSignals.from(SignalSnapshot.empty(), gps: gps);
    expect(
        off.rows.firstWhere((r) => r.entry.name == 'gps_ground_speed').isLive,
        isFalse);
  });
}
