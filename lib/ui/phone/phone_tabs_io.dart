import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vehicle_defs/vehicle_defs.dart';

import 'package:vehicle_mobile/models/rider_input.dart';
import 'package:vehicle_mobile/services/bike_live.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/dispatch/assistant_switch.dart';
import 'package:vehicle_mobile/services/dispatch/bike_live_flag.dart';
import 'package:vehicle_mobile/services/ride_motion.dart';
import 'package:vehicle_mobile/services/ride_session_controller.dart';
import 'package:vehicle_mobile/ui/diagnostics_screen.dart';
import 'package:vehicle_mobile/ui/live_screen.dart';
import 'package:vehicle_mobile/ui/phone/phone_tabs.dart';
import 'package:vehicle_mobile/ui/record_screen.dart';
import 'package:vehicle_mobile/ui/signals_screen.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';

/// Phone tabs only on Android and iOS; desktop builds (macOS) return null and
/// show the computer layout (Assistant, Rides, Faults, Settings).
PhoneTabs? createPhoneTabs() {
  final platform = defaultTargetPlatform;
  if (kIsWeb ||
      (platform != TargetPlatform.android && platform != TargetPlatform.iOS)) {
    return null;
  }
  return IoPhoneTabs();
}

/// The real phone destinations. One BLE connection is shared by every screen,
/// so recording captures the same live connection Live and Signals show.
///
/// Also owns the "bike live" state (T86, D-148): the ride session follows it
/// and the native assistant dispatcher reads it through a flag.
class IoPhoneTabs implements PhoneTabs {
  IoPhoneTabs(
      {BleService? bleService,
      TelemetryStore? store,
      BikeLiveFlagSink? flagSink,
      AssistantSwitchPort? switchPort})
      : bleService = bleService ?? BleService(),
        _ownsStore = store == null {
    _store = store ?? (TelemetryStore()..attach(this.bleService));
    session = RideSessionController(bleService: this.bleService);
    bikeLive = BikeLiveService()
      ..attach(
        connection: this.bleService.connectionStream,
        // An empty packetVersion-0 record is a decode failure, not a frame.
        frames: this.bleService.telemetryStream.where((d) => d.packetVersion != 0),
        initiallyConnected: _store.connected,
      );
    _store.addListener(_feedMotion);
    _autoSession = AutoRideSession(bikeLive: bikeLive, session: session);
    _flagWriter = BikeLiveFlagWriter(
        bikeLive: bikeLive, sink: flagSink ?? ChannelBikeLiveFlagSink());
    // D-148 amendment: ours is the default assistant for the length of a ride.
    _switchPolicy = AssistantSwitchPolicy(
        rideActive: _autoSession.rideActive,
        port: switchPort ?? ChannelAssistantSwitchPort())
      ..start();
  }

  final BleService bleService;
  final bool _ownsStore;
  late final TelemetryStore _store;

  /// The ride session shared by the Record screen and the auto driver.
  late final RideSessionController session;

  /// Moving from the catalog speed signal with hysteresis (D-151).
  final RideMotion _motion = RideMotion();

  void _feedMotion() {
    final speed = _store.snapshot.byName(VehicleSignalNames.vehicleSpeed);
    _motion.onSpeed(
        speed != null && speed.isLive ? speed.value : null, DateTime.now());
  }

  @override
  ValueListenable<bool> get moving => _motion;

  @override
  SignalReadout? readoutFor(String phrase,
          {Map<String, List<String>> aliases = const {}}) =>
      resolveSignalReadout(_store.snapshot, phrase, aliases: aliases);

  /// Link up and fresh frames (D-148 item 2).
  late final BikeLiveService bikeLive;
  late final AutoRideSession _autoSession;
  late final BikeLiveFlagWriter _flagWriter;
  late final AssistantSwitchPolicy _switchPolicy;

  @override
  Widget live({required VoidCallback onOpenRecord}) => LiveScreen(
      store: _store, bleService: bleService, onOpenRecord: onOpenRecord);

  @override
  Widget signals() => SignalsScreen(store: _store);

  @override
  Widget record({required ValueListenable<int> settingsChanged}) =>
      RecordScreen(
        bleService: bleService,
        session: session,
        initiallyConnected: _store.connected,
        settingsChanged: settingsChanged,
      );

  @override
  Widget diagnostics() => DiagnosticsScreen(store: _store);

  @override
  Stream<RiderInputAction>? get riderInputActions => bleService.riderInputActionStream;

  @override
  void dispose() {
    _store.removeListener(_feedMotion);
    _motion.dispose();
    _switchPolicy.dispose();
    _flagWriter.dispose();
    _autoSession.dispose();
    bikeLive.dispose();
    session.dispose();
    if (_ownsStore) _store.dispose();
  }
}
