import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How long the native dispatcher trusts a "live" flag without a refresh. If
/// the app process dies while live, the flag expires on its own and the
/// dispatcher forwards to the standard assistant (D-148 item 4).
const Duration kBikeLiveFlagTtl = Duration(seconds: 5);

/// How often a live flag is refreshed.
const Duration kBikeLiveFlagHeartbeat = Duration(seconds: 1);

/// Where the flag goes. The real sink is the Android method channel; tests
/// record the calls.
abstract interface class BikeLiveFlagSink {
  /// [untilEpochMs] is the wall-clock time until which "live" holds; 0 means
  /// not live.
  Future<void> publish(int untilEpochMs);
}

/// Android bridge: stores the flag in the native preferences the dispatcher
/// reads synchronously (no network, no Flutter engine needed).
class ChannelBikeLiveFlagSink implements BikeLiveFlagSink {
  ChannelBikeLiveFlagSink({MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel(channelName),
        _supported = supported ?? _isAndroid;

  static const String channelName = 'vehicle_mobile/dispatch';

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel _channel;
  final bool _supported;

  @override
  Future<void> publish(int untilEpochMs) async {
    if (!_supported) return;
    try {
      await _channel
          .invokeMethod<void>('setBikeLive', {'untilMs': untilEpochMs});
    } on PlatformException {
      // The dispatcher then sees no flag and forwards.
    } on MissingPluginException {
      // Not running inside the Android shell.
    }
  }
}

/// Keeps the native flag current from a "bike live" signal: written at once
/// on every change, refreshed every [heartbeat] while live.
class BikeLiveFlagWriter {
  BikeLiveFlagWriter({
    required this.bikeLive,
    required this.sink,
    this.ttl = kBikeLiveFlagTtl,
    this.heartbeat = kBikeLiveFlagHeartbeat,
    int Function()? nowMs,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    bikeLive.addListener(_onChange);
    _onChange();
  }

  final ValueListenable<bool> bikeLive;
  final BikeLiveFlagSink sink;
  final Duration ttl;
  final Duration heartbeat;
  final int Function() _nowMs;
  Timer? _timer;

  void _onChange() {
    _timer?.cancel();
    _timer = null;
    if (bikeLive.value) {
      _publishLive();
      _timer = Timer.periodic(heartbeat, (_) => _publishLive());
    } else {
      unawaited(sink.publish(0));
    }
  }

  void _publishLive() => unawaited(sink.publish(_nowMs() + ttl.inMilliseconds));

  void dispose() {
    _timer?.cancel();
    bikeLive.removeListener(_onChange);
    unawaited(sink.publish(0));
  }
}
