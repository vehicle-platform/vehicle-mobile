import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:vehicle_mobile/models/rider_input.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';

/// The phone-only destinations (live BLE telemetry, signals, recording,
/// diagnostics). Behind this interface so the shell and `main.dart` never
/// import BLE, `dart:io` or path_provider code: the web build compiles only
/// the stub (D-121 item 3), and desktop/web hide these screens.
abstract class PhoneTabs {
  Widget live({required VoidCallback onOpenRecord});
  Widget signals();
  Widget record({required ValueListenable<int> settingsChanged});
  Widget diagnostics();

  /// Handlebar push-to-talk actions (BLE `riderInput`, D-121 item 5); null
  /// where there is no BLE.
  Stream<RiderInputAction>? get riderInputActions;

  /// True while the bike is moving (vehicle speed with hysteresis, D-151);
  /// null where there is no BLE.
  ValueListenable<bool>? get moving;

  /// Resolves a spoken request ("show coolant") against the signal catalog
  /// and the newest values; null when no catalog signal matches (D-145).
  SignalReadout? readoutFor(String phrase,
      {Map<String, List<String>> aliases});
  void dispose();
}
