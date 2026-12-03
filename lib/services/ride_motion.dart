import 'package:flutter/foundation.dart';

/// Moving above this vehicle speed for [kMovingFor] flips to "moving".
/// PROVISIONAL (D-151): tune on the bike.
const double kMovingAboveKmh = 5;

/// How long the speed must stay above [kMovingAboveKmh]. PROVISIONAL.
const Duration kMovingFor = Duration(seconds: 3);

/// Below this speed for [kStoppedFor] flips back to "stopped". PROVISIONAL.
const double kStoppedBelowKmh = 2;

/// How long the speed must stay below [kStoppedBelowKmh]. PROVISIONAL.
const Duration kStoppedFor = Duration(seconds: 5);

/// "Moving" derived from the vehicle speed (the catalog speed signal) with
/// hysteresis, so a traffic light does not flip the assistant between its
/// riding voice mode and the parked chat (D-151). Pure Dart: the caller passes
/// the time, so tests run on fake time. Between the two thresholds the state
/// holds; a missing speed counts as stopped.
class RideMotion extends ChangeNotifier implements ValueListenable<bool> {
  RideMotion({
    this.movingAbove = kMovingAboveKmh,
    this.movingFor = kMovingFor,
    this.stoppedBelow = kStoppedBelowKmh,
    this.stoppedFor = kStoppedFor,
  });

  final double movingAbove;
  final Duration movingFor;
  final double stoppedBelow;
  final Duration stoppedFor;

  bool _moving = false;
  DateTime? _since;

  @override
  bool get value => _moving;

  /// Feeds one speed sample (km/h, null when there is no valid speed).
  void onSpeed(double? kmh, DateTime now) {
    if (!_moving) {
      if (kmh != null && kmh > movingAbove) {
        _since ??= now;
        if (now.difference(_since!) >= movingFor) _set(true);
      } else {
        _since = null;
      }
    } else {
      if (kmh == null || kmh < stoppedBelow) {
        _since ??= now;
        if (now.difference(_since!) >= stoppedFor) _set(false);
      } else {
        _since = null;
      }
    }
  }

  void _set(bool moving) {
    _since = null;
    if (_moving == moving) return;
    _moving = moving;
    notifyListeners();
  }
}
