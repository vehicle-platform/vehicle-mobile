import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:vehicle_defs/vehicle_defs.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:vehicle_mobile/models/session_meta.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/bike_live.dart';
import 'package:vehicle_mobile/services/recording_activity.dart';
import 'package:vehicle_mobile/services/session_recorder.dart';

/// Preferences key of the metadata the Record form last used.
const String kLastUsedMetaPrefsKey = 'session_recorder.last_used_meta';

/// Owns the [SessionRecorder] and feeds it from one [BleService], so a ride
/// session can run without the Record screen being open (T86: the session
/// follows "bike live"). The Record screen and [AutoRideSession] share it.
class RideSessionController implements RideSessionPort {
  RideSessionController({
    required BleService bleService,
    SessionRecorder? recorder,
    Future<SessionMeta> Function()? autoMeta,
  })  : _ble = bleService,
        recorder = recorder ?? SessionRecorder(),
        _autoMeta = autoMeta {
    _subs
      ..add(_ble.rawPacketStream.listen(this.recorder.handleRawPacket))
      ..add(_ble.rawImuBlockStream.listen(this.recorder.handleRawImuBlock))
      ..add(_ble.rawGpsBlockStream.listen(this.recorder.handleRawGpsBlock))
      ..add(_ble.rawVehicleSignalBlockStream
          .listen(this.recorder.handleRawVehicleSignalBlock))
      ..add(_ble.gpsLinkStream.listen(this.recorder.handleGpsLinkStatus))
      ..add(_ble.mtuStream.listen(this.recorder.handleMtuNegotiated))
      ..add(_ble.connectionStream.listen(this.recorder.handleConnectionChange));
    this.recorder.addListener(_onRecorderChanged);
  }

  final BleService _ble;
  final SessionRecorder recorder;
  final Future<SessionMeta> Function()? _autoMeta;
  final List<StreamSubscription<Object?>> _subs = [];

  @override
  bool get isRecording => recorder.isRecording;

  @override
  String? get sessionId => isRecording ? recorder.currentSessionId : null;

  void _onRecorderChanged() {
    RecordingActivity.active.value = recorder.isRecording;
  }

  /// Starts a session with [meta] (the Record form).
  Future<SessionMeta> start(SessionMeta meta) async {
    final finalMeta = await recorder.start(meta);
    // The GPS subscription may have settled before this recording started.
    recorder.handleGpsLinkStatus(_ble.gpsLinkStatus);
    await _setWakelock(true);
    return finalMeta;
  }

  @override
  Future<void> startAuto() async {
    final meta = await (_autoMeta ?? loadAutoMeta)();
    await start(meta);
  }

  @override
  Future<SessionSummary> stop() async {
    final summary = await recorder.stop();
    await _setWakelock(false);
    return summary;
  }

  Future<void> _setWakelock(bool on) async {
    try {
      await (on ? WakelockPlus.enable() : WakelockPlus.disable());
    } catch (_) {
      // No wakelock plugin (tests, desktop): recording is unaffected.
    }
  }

  /// Metadata of an automatic session: the Record form's last-used values
  /// plus a note saying how it started.
  Future<SessionMeta> loadAutoMeta() async {
    Map<String, dynamic> json = const {};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kLastUsedMetaPrefsKey);
      if (raw != null) json = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      // No previous values: defaults.
    }
    return SessionMeta(
      sessionId: '',
      createdUtc: '',
      riderName: json['rider_name'] as String?,
      riderWeightKg: (json['rider_weight_kg'] as num?)?.toDouble(),
      extraLoadKg: (json['extra_load_kg'] as num?)?.toDouble(),
      ambientTempC: (json['ambient_temp_c'] as num?)?.toDouble(),
      weather: json['weather'] as String? ?? 'unknown',
      tirePressureFrontBar:
          (json['tire_pressure_front_bar'] as num?)?.toDouble(),
      tirePressureRearBar: (json['tire_pressure_rear_bar'] as num?)?.toDouble(),
      fuelLevel: json['fuel_level'] as String?,
      vehicleConfig: json['vehicle_config'] as String?,
      conditionLabel: json['condition_label'] as String? ?? 'healthy',
      routeType: json['route_type'] as String?,
      note: 'auto-started by bike live (D-148)',
      deviceName: _ble.connectedDeviceName,
      requestedMtu: BleGatt.requestedMtu,
    );
  }

  /// Stops a running session (best effort) and releases the BLE listeners.
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    recorder.removeListener(_onRecorderChanged);
    if (recorder.isRecording) {
      unawaited(recorder.stop());
      unawaited(_setWakelock(false));
    }
    RecordingActivity.active.value = false;
  }
}
