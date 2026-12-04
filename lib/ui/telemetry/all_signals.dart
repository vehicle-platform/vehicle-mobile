import 'package:vehicle_defs/vehicle_defs.dart';

import 'package:vehicle_mobile/models/gps_block.dart';
import 'package:vehicle_mobile/models/telemetry_data.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';

// Every signal of the platform for the Signals screen: the ECU DIDs, the
// sensors and the derived signals of `vehicleCatalogEntries`, grouped by the
// generated category taxonomy. Pure Dart, unit tested without a widget tree.
// The phone computes nothing: a derived signal has a value only if some source
// hands the phone one, otherwise the row says where it is computed.

/// Kind filter of the Signals screen. `polled` and `candidates` are the two
/// states of the measured (DID) signals.
enum SignalKindFilter { all, polled, candidates, sensors, derived }

/// Where a signal without a value on the phone is computed.
enum SignalSource { rtCore, server }

/// One row of the Signals screen.
class CatalogRow {
  const CatalogRow(
      {required this.entry, this.view, this.liveValue, this.liveText});

  final VehicleCatalogEntry entry;

  /// The DID view (state, age) for a polled or candidate DID; null otherwise.
  final SignalView? view;

  /// A live value the phone has for a sensor (BLE), else null.
  final double? liveValue;
  final String? liveText;

  bool get isLive => view?.isLive ?? liveText != null;

  /// Value text, or [noValueText] when the phone has none.
  String get valueText =>
      view != null ? view!.valueText : (liveText ?? noValueText);

  String get unitText => displayUnit(entry.unit);

  /// Where the value comes from when the phone has none: rt-core for the ECU
  /// DIDs, sensors and class A/B derived signals, the server for class C/D.
  SignalSource get source => entry.kind == VehicleSignalKind.derived &&
          (entry.signalClass == 'C' || entry.signalClass == 'D')
      ? SignalSource.server
      : SignalSource.rtCore;

  bool matches(SignalKindFilter kind) => switch (kind) {
        SignalKindFilter.all => true,
        SignalKindFilter.polled => view?.signal.isPolled ?? false,
        SignalKindFilter.candidates => entry.kind == VehicleSignalKind.did &&
            !(view?.signal.isPolled ?? false),
        SignalKindFilter.sensors => entry.kind == VehicleSignalKind.sensor,
        SignalKindFilter.derived => entry.kind == VehicleSignalKind.derived,
      };
}

/// The rows of one category.
class CategoryGroup {
  const CategoryGroup({required this.category, required this.rows});

  final VehicleSignalCategory category;
  final List<CatalogRow> rows;

  int get liveCount => rows.where((r) => r.isLive).length;
}

/// The whole catalog against the live state.
class AllSignals {
  const AllSignals._(this.rows);

  /// One row per catalog entry, in catalog order.
  final List<CatalogRow> rows;

  /// [snapshot] is the DID view; [gps] and [data] feed the sensors the phone
  /// receives over BLE (GPS block, lean angle of the telemetry packet).
  factory AllSignals.from(
    SignalSnapshot snapshot, {
    GpsBlock? gps,
    TelemetryData? data,
    bool connected = false,
  }) {
    final dids = {for (final v in snapshot.signals) v.signal.name: v};
    final live = <String, double>{};
    if (connected) {
      if (gps != null) {
        live['gps_ground_speed'] = gps.groundSpeedMps;
        live['gps_speed_accuracy'] = gps.speedAccuracyMps;
        live['gps_heading'] = gps.headingOfMotionDeg;
        live['gps_fix_type'] = gps.fixType.toDouble();
      }
      final lean = data?.leanAngle;
      if (data != null && data.leanValid && lean != null) {
        live['lean_angle'] = lean;
      }
    }
    return AllSignals._(List<CatalogRow>.unmodifiable([
      for (final e in vehicleCatalogEntries)
        if (live.containsKey(e.name))
          CatalogRow(
              entry: e,
              liveValue: live[e.name],
              liveText: live[e.name]!
                  .toStringAsFixed(e.name == 'gps_fix_type' ? 0 : 1))
        else
          CatalogRow(entry: e, view: dids[e.name]),
    ]));
  }

  /// Rows in category order, empty categories skipped. [category] limits to one
  /// category id; [kind] filters by kind.
  List<CategoryGroup> groups(
      {String? category, SignalKindFilter kind = SignalKindFilter.all}) {
    final result = <CategoryGroup>[];
    for (final c in vehicleSignalCategories) {
      if (category != null && c.id != category) {
        continue;
      }
      final members = rows
          .where((r) => r.entry.category == c.id && r.matches(kind))
          .toList(growable: false);
      if (members.isNotEmpty) {
        result.add(CategoryGroup(category: c, rows: members));
      }
    }
    return result;
  }

  int get liveCount => rows.where((r) => r.isLive).length;
}
