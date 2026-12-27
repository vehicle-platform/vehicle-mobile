import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vehicle_defs/vehicle_defs.dart';
import 'package:vehicle_mobile/models/gps_block.dart';
import 'package:vehicle_mobile/models/rider_input.dart';
import 'package:vehicle_mobile/models/telemetry_data.dart';
import 'package:vehicle_mobile/services/paired_bike.dart';

/// BLE client. GATT UUIDs and the requested ATT MTU come from the generated
/// [BleGatt] (vehicle-defs `ble/ble_schema.json`, D-061); nothing about
/// the GATT layout is hand-written here.
class BleService {
  BleService({this.pairedBike = const PairedBikeStore()});

  /// The bike to connect to once a pairing succeeded (MOB-4).
  final PairedBikeStore pairedBike;

  bool _otherBikeSeen = false;

  /// The last scan saw a device with a bike's name that is not the paired one
  /// (it is never connected). Lets the UI say why nothing connects.
  bool get otherBikeSeen => _otherBikeSeen;

  /// Advertised-name prefix of the vehicle's BLE server; only a hint, used
  /// until a bike is paired (see [matchBike]). Exposed so callers
  /// (e.g. session metadata) can reference the same constant instead of
  /// hand-copying the literal. Not part of the BLE schema (a scan filter, not
  /// a layout fact).
  static const String targetDeviceNamePrefix = "Honda-CL250";

  BluetoothDevice? _targetDevice;
  BluetoothCharacteristic? _rxCharacteristic;
  StreamSubscription? _scanSubscription;
  StreamSubscription? _deviceStateSubscription;
  StreamSubscription? _valueSubscription;
  StreamSubscription? _imuValueSubscription;
  StreamSubscription? _gpsValueSubscription;
  StreamSubscription? _vehicleSignalsValueSubscription;
  StreamSubscription? _riderInputSubscription;
  StreamSubscription<int>? _mtuSubscription;

  final StreamController<TelemetryData> _telemetryStreamController = StreamController<TelemetryData>.broadcast();
  Stream<TelemetryData> get telemetryStream => _telemetryStreamController.stream;

  /// Every raw BLE notification payload, before decoding. Used by the ride
  /// session recorder to keep a re-decodable record (raw_hex) and to
  /// classify decode errors independently of [telemetryStream].
  final StreamController<Uint8List> _rawPacketStreamController = StreamController<Uint8List>.broadcast();
  Stream<Uint8List> get rawPacketStream => _rawPacketStreamController.stream;

  /// Every raw IMU block notification payload, before decoding. Old
  /// firmware has no `imu` characteristic at all, so this stream may simply
  /// never emit for such a connection -- that is not itself an error.
  final StreamController<Uint8List> _rawImuBlockStreamController = StreamController<Uint8List>.broadcast();
  Stream<Uint8List> get rawImuBlockStream => _rawImuBlockStreamController.stream;

  /// Every raw GPS block notification payload, before decoding (D-060).
  /// Emits only while [gpsLinkStatus] is subscribed; firmware without a GPS
  /// has no `gps` characteristic, so this may never emit.
  final StreamController<Uint8List> _rawGpsBlockStreamController = StreamController<Uint8List>.broadcast();
  Stream<Uint8List> get rawGpsBlockStream => _rawGpsBlockStreamController.stream;

  /// Every raw vehicle-signal block notification payload, before decoding
  /// (D-066 item 4). Old firmware has no `vehicleSignals` characteristic, so
  /// this may never emit for such a connection -- that is not an error.
  final StreamController<Uint8List> _rawVehicleSignalBlockStreamController =
      StreamController<Uint8List>.broadcast();
  Stream<Uint8List> get rawVehicleSignalBlockStream => _rawVehicleSignalBlockStreamController.stream;

  /// Handlebar push-to-talk (D-047, D-121 item 5): the `riderInput` block
  /// stream decoded by [RiderInputTracker] (dedupe by seq, loss count,
  /// resync from `flags.buttonDown`, stale presses ignored). Older firmware
  /// has no such characteristic, so this simply never emits. Informational
  /// only: no safety path reads it (invariant 3).
  final RiderInputTracker riderInputTracker = RiderInputTracker();
  final StreamController<RiderInputAction> _riderInputActionController =
      StreamController<RiderInputAction>.broadcast();
  Stream<RiderInputAction> get riderInputActionStream => _riderInputActionController.stream;

  /// Feeds the freshness reference of the rider-input tracker with the node
  /// clock of any other block. Uses only the generated offsets.
  void _noteNodeTime(Uint8List block, int offset) {
    if (block.length < offset + 4) return;
    riderInputTracker.noteDeviceTime(ByteData.sublistView(block).getUint32(offset, Endian.little));
  }

  /// The `gps` subscription state of the current connection (D-062: bonded
  /// link required). The latest value is also kept in [gpsLinkStatus].
  final StreamController<GpsLinkStatus> _gpsLinkStreamController = StreamController<GpsLinkStatus>.broadcast();
  Stream<GpsLinkStatus> get gpsLinkStream => _gpsLinkStreamController.stream;
  GpsLinkStatus _gpsLinkStatus = GpsLinkStatus.disconnected;
  GpsLinkStatus get gpsLinkStatus => _gpsLinkStatus;

  void _setGpsLink(GpsLinkStatus status) {
    _gpsLinkStatus = status;
    _gpsLinkStreamController.add(status);
  }

  final StreamController<bool> _connectionStateController = StreamController<bool>.broadcast();
  Stream<bool> get connectionStream => _connectionStateController.stream;

  /// Negotiated ATT MTU, updated after [requestMtu] (Android) or whenever
  /// the platform reports a change (`device.mtu` in flutter_blue_plus).
  /// `null` before any connection has been made.
  final StreamController<int> _mtuStreamController = StreamController<int>.broadcast();
  Stream<int> get mtuStream => _mtuStreamController.stream;
  int? _negotiatedMtu;
  int? get negotiatedMtu => _negotiatedMtu;

  bool _isConnecting = false;

  /// Name of the currently connected device, if any and if known.
  String? get connectedDeviceName {
    final device = _targetDevice;
    if (device == null) return null;
    if (device.platformName.isNotEmpty) return device.platformName;
    if (device.advName.isNotEmpty) return device.advName;
    return null;
  }

  Future<bool> _requestPermissions() async {
    Map<Permission, PermissionStatus> statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    return statuses[Permission.bluetoothScan] != PermissionStatus.denied &&
           statuses[Permission.bluetoothConnect] != PermissionStatus.denied;
  }

  Future<void> connectToBike() async {
    if (_isConnecting) return;
    _isConnecting = true;

    try {
      await _requestPermissions();

      await FlutterBluePlus.stopScan();
      await _scanSubscription?.cancel();
      _otherBikeSeen = false;
      final pairedId = await pairedBike.load();

      // Start scanning for Honda CL250 BLE server
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));

      _scanSubscription = FlutterBluePlus.scanResults.listen((results) async {
        for (ScanResult r in results) {
          final devName = r.device.platformName.isNotEmpty ? r.device.platformName : r.device.advName;
          final match = matchBike(
            id: r.device.remoteId.str,
            name: devName,
            namePrefix: targetDeviceNamePrefix,
            pairedId: pairedId,
          );
          if (match == BikeMatch.otherBike) _otherBikeSeen = true;
          if (match == BikeMatch.connect) {
            await _scanSubscription?.cancel();
            _scanSubscription = null;
            await FlutterBluePlus.stopScan();

            _targetDevice = r.device;

            // Monitor device connection state changes
            await _deviceStateSubscription?.cancel();
            _deviceStateSubscription = _targetDevice!.connectionState.listen((state) {
              final isConn = (state == BluetoothConnectionState.connected);
              _connectionStateController.add(isConn);
              if (!isConn) {
                _valueSubscription?.cancel();
                _imuValueSubscription?.cancel();
                _gpsValueSubscription?.cancel();
                _vehicleSignalsValueSubscription?.cancel();
                _riderInputSubscription?.cancel();
                riderInputTracker.reset();
                _mtuSubscription?.cancel();
                _setGpsLink(GpsLinkStatus.disconnected);
              }
            });

            await _targetDevice!.connect(autoConnect: false);

            // Track the negotiated MTU (flutter_blue_plus seeds this stream
            // with the current value immediately on listen, so this also
            // captures iOS's automatic negotiation).
            await _mtuSubscription?.cancel();
            _mtuSubscription = _targetDevice!.mtu.listen((mtu) {
              _negotiatedMtu = mtu;
              _mtuStreamController.add(mtu);
            }, onError: (err) {
              debugPrint("BLE mtu stream error: $err");
            });

            // Android only: request a larger MTU so the firmware can send
            // the full-size telemetry layout (version 3 or 4) and full-size
            // IMU blocks instead of falling back to version 2 / suspending
            // IMU notifications (schema `gatt.mtu.rule`). iOS negotiates its
            // own MTU and has no equivalent API, so this is a no-op there.
            if (!kIsWeb && Platform.isAndroid) {
              try {
                await _targetDevice!.requestMtu(BleGatt.requestedMtu);
              } catch (e) {
                debugPrint("BLE requestMtu error: $e");
              }
            }

            BluetoothCharacteristic? gpsCharacteristic;
            List<BluetoothService> services = await _targetDevice!.discoverServices();
            for (var service in services) {
              if (service.uuid.toString().toLowerCase() == BleGatt.serviceUuid.toLowerCase()) {
                for (var characteristic in service.characteristics) {
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.telemetryCharacteristicUuid.toLowerCase()) {
                    await _valueSubscription?.cancel();

                    // Listen to notifications
                    _valueSubscription = characteristic.lastValueStream.listen((value) {
                      if (value.isNotEmpty) {
                        final bytes = Uint8List.fromList(value);
                        _rawPacketStreamController.add(bytes);
                        final data = TelemetryData.fromBinaryBuffer(bytes);
                        final nodeTime = data.deviceTimeMs;
                        if (nodeTime != null) riderInputTracker.noteDeviceTime(nodeTime);
                        _telemetryStreamController.add(data);
                      }
                    }, onError: (err) {
                      debugPrint("BLE value stream error: $err");
                    });

                    await characteristic.setNotifyValue(true);
                  }
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.imuCharacteristicUuid.toLowerCase()) {
                    // Old firmware does not expose this characteristic at
                    // all; it simply never appears in this loop, and
                    // rawImuBlockStream then just never emits.
                    await _imuValueSubscription?.cancel();

                    _imuValueSubscription = characteristic.lastValueStream.listen((value) {
                      if (value.isNotEmpty) {
                        final bytes = Uint8List.fromList(value);
                        _noteNodeTime(bytes, BleImuHeaderOffsets.deviceTimeMs);
                        _rawImuBlockStreamController.add(bytes);
                      }
                    }, onError: (err) {
                      debugPrint("BLE IMU value stream error: $err");
                    });

                    await characteristic.setNotifyValue(true);
                  }
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.vehicleSignalsCharacteristicUuid.toLowerCase()) {
                    // No bonding needed (like telemetry and IMU). Old firmware
                    // lacks the characteristic and never reaches this branch;
                    // a subscribe failure must not affect the other streams.
                    try {
                      await _vehicleSignalsValueSubscription?.cancel();
                      _vehicleSignalsValueSubscription = characteristic.lastValueStream.listen((value) {
                        if (value.isNotEmpty) {
                          final bytes = Uint8List.fromList(value);
                          _noteNodeTime(bytes, BleVehicleSignalHeaderOffsets.deviceTimeMs);
                          _rawVehicleSignalBlockStreamController.add(bytes);
                        }
                      }, onError: (err) {
                        debugPrint("BLE vehicle-signals value stream error: ${redactDeviceIds('$err')}");
                      });
                      await characteristic.setNotifyValue(true);
                    } catch (e) {
                      await _vehicleSignalsValueSubscription?.cancel();
                      _vehicleSignalsValueSubscription = null;
                      debugPrint("BLE vehicle-signals subscribe failed: ${redactDeviceIds('$e')}");
                    }
                  }
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.riderInputCharacteristicUuid.toLowerCase()) {
                    // Handlebar push-to-talk. No bonding needed; old firmware
                    // lacks it and never reaches this branch. A failure here
                    // must not affect the other streams.
                    try {
                      await _riderInputSubscription?.cancel();
                      _riderInputSubscription = characteristic.lastValueStream.listen((value) {
                        if (value.isEmpty) return;
                        for (final action in riderInputTracker.accept(Uint8List.fromList(value))) {
                          _riderInputActionController.add(action);
                        }
                      }, onError: (err) {
                        debugPrint("BLE rider-input value stream error: ${redactDeviceIds('$err')}");
                      });
                      await characteristic.setNotifyValue(true);
                    } catch (e) {
                      await _riderInputSubscription?.cancel();
                      _riderInputSubscription = null;
                      debugPrint("BLE rider-input subscribe failed: ${redactDeviceIds('$e')}");
                    }
                  }
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.gpsCharacteristicUuid.toLowerCase()) {
                    gpsCharacteristic = characteristic;
                  }
                  if (characteristic.uuid.toString().toLowerCase() == BleGatt.telematicsRxCharacteristicUuid.toLowerCase()) {
                    _rxCharacteristic = characteristic;
                  }
                }
              }
            }

            // GPS last, after telemetry and IMU are already flowing: its
            // bonding step may wait on the user, and a failure here must
            // never affect the other two (D-062 item 1).
            if (gpsCharacteristic == null) {
              _setGpsLink(const GpsLinkStatus(GpsLinkState.notOffered));
            } else {
              await _subscribeGps(_targetDevice!, gpsCharacteristic);
              // The gps subscription needs a bonded link, so it proves the
              // pairing: from now on only this device is connected.
              if (_gpsLinkStatus.state == GpsLinkState.subscribed) {
                await pairedBike.save(r.device.remoteId.str);
              }
            }
            break;
          }
        }
      });
    } catch (e) {
      debugPrint("BLE connect error: $e");
      _connectionStateController.add(false);
    } finally {
      _isConnecting = false;
    }
  }

  /// Subscribes to the `gps` characteristic, once per connection (D-062).
  ///
  /// Its CCCD accepts only encrypted writes, so the link must be bonded. On
  /// Android an unbonded device is bonded first (`createBond` shows the
  /// system pairing dialog); iOS starts pairing on its own when the CCCD
  /// write is rejected for insufficient authentication. The node clears the
  /// CCCD on every connect, so this runs again on each new connection. A
  /// failure is reported as [GpsLinkState.failed] (device ids redacted) and
  /// not retried until the next connection.
  Future<void> _subscribeGps(BluetoothDevice device, BluetoothCharacteristic characteristic) async {
    _setGpsLink(const GpsLinkStatus(GpsLinkState.subscribing));
    bool? bondedBefore;
    var bondedNow = false;
    try {
      if (!kIsWeb && Platform.isAndroid) {
        bondedBefore = await device.bondState.first == BluetoothBondState.bonded;
        if (!bondedBefore) {
          await device.createBond();
          bondedNow = true;
        }
      }

      await _gpsValueSubscription?.cancel();
      _gpsValueSubscription = characteristic.lastValueStream.listen((value) {
        if (value.isNotEmpty) {
          final bytes = Uint8List.fromList(value);
          _noteNodeTime(bytes, BleGpsOffsets.deviceTimeMs);
          _rawGpsBlockStreamController.add(bytes);
        }
      }, onError: (err) {
        debugPrint("BLE GPS value stream error: ${redactDeviceIds('$err')}");
      });

      await characteristic.setNotifyValue(true);
      _setGpsLink(const GpsLinkStatus(GpsLinkState.subscribed));
    } catch (e) {
      await _gpsValueSubscription?.cancel();
      _gpsValueSubscription = null;
      final reason = redactDeviceIds('$e');
      debugPrint("BLE GPS subscribe failed: $reason");
      _setGpsLink(GpsLinkStatus(
        GpsLinkState.failed,
        reason: reason,
        failure: GpsLinkFailure.of(bondedBefore: bondedBefore, bondedNow: bondedNow),
      ));
    }
  }

  /// `|` separates the fields of the telematics write and the receiver
  /// (vehicle-connectivity-node `TelematicsParser`) has no escape for it, so a
  /// title containing `|` would inject fields: replace it (and line breaks)
  /// with a space (audit C-11).
  static String _telematicsText(String text) => text.replaceAll(RegExp(r'[|\r\n]'), ' ');

  Future<void> syncTelematics(String songTitle, String artistName, int navDist) async {
    if (_rxCharacteristic != null && _targetDevice != null) {
      try {
        final payload = "SONG:${_telematicsText(songTitle)}|ARTIST:${_telematicsText(artistName)}|DIST:$navDist|ICON:1";
        await _rxCharacteristic!.write(utf8.encode(payload), withoutResponse: true);
      } catch (e) {
        debugPrint("BLE sync write error: $e");
      }
    }
  }

  Future<void> disconnect() async {
    await _scanSubscription?.cancel();
    await _valueSubscription?.cancel();
    await _imuValueSubscription?.cancel();
    await _gpsValueSubscription?.cancel();
    await _vehicleSignalsValueSubscription?.cancel();
    await _riderInputSubscription?.cancel();
    riderInputTracker.reset();
    await _mtuSubscription?.cancel();
    await _deviceStateSubscription?.cancel();
    if (_targetDevice != null) {
      await _targetDevice!.disconnect();
      _targetDevice = null;
    }
    _negotiatedMtu = null;
    _setGpsLink(GpsLinkStatus.disconnected);
    _connectionStateController.add(false);
  }
}

