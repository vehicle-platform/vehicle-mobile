import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The bike this phone is paired with (D-157, QUALITY MOB-4). The advertised
/// name can be copied by any device, so once a pairing succeeded only the
/// remembered one is connected. Lives on the phone only; never logged or
/// uploaded, since the id is a hardware address on Android.
class PairedBikeStore {
  const PairedBikeStore();

  static const String keyId = 'ble.paired_bike_id';

  static final ValueNotifier<int> _changes = ValueNotifier(0);

  /// Fires after [save] and [forget], so an open screen can reload.
  static Listenable get changes => _changes;

  /// The remembered device id, or null when no bike was paired yet.
  Future<String?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(keyId) ?? '';
    return id.isEmpty ? null : id;
  }

  Future<void> save(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyId, id);
    _changes.value++;
  }

  Future<void> forget() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyId);
    _changes.value++;
  }
}

/// Last four characters of a device id, enough to tell two bikes apart.
String shortDeviceId(String id) {
  final plain = id.replaceAll(RegExp('[^0-9A-Za-z]'), '');
  return plain.length <= 4 ? plain : plain.substring(plain.length - 4);
}

/// What one advertising device means for the connect step.
enum BikeMatch {
  /// Connect to it.
  connect,

  /// It carries a bike's name but is not the paired one: never connected.
  otherBike,

  /// Not a bike.
  ignore,
}

/// With a remembered bike ([pairedId]) only that id matches, whatever name it
/// carries. Without one the name is the only hint there is.
BikeMatch matchBike({
  required String id,
  required String name,
  required String namePrefix,
  required String? pairedId,
}) {
  if (pairedId != null && id.toUpperCase() == pairedId.toUpperCase()) {
    return BikeMatch.connect;
  }
  if (!name.contains(namePrefix)) return BikeMatch.ignore;
  return pairedId == null ? BikeMatch.connect : BikeMatch.otherBike;
}
