import 'dart:async';

import 'package:flutter/foundation.dart';

/// A telemetry frame must have arrived within this window for the bike to
/// count as live (D-148 item 2). PROVISIONAL: tune on the bike.
const Duration kBikeLiveFreshWindow = Duration(seconds: 3);

/// Frames inside the window needed before the bike counts as live. Together
/// with the window this is the hysteresis: one stray frame does not flip the
/// state, silence for a whole window does.
const int kBikeLiveEnterFrames = 2;

/// How long "not live" must last before an automatically started ride session
/// stops (D-148 item 3). PROVISIONAL.
const Duration kRideSessionGrace = Duration(seconds: 60);

/// "Bike live" (D-148): the phone holds the BLE link to the connectivity node
/// AND bike data is flowing (fresh telemetry frames). Single source of truth
/// for the auto ride session and the assistant dispatcher.
///
/// Pure Dart: it consumes a connection stream and a frame stream and uses
/// only timers (no wall clock), so tests drive it with fake time.
class BikeLiveService extends ChangeNotifier implements ValueListenable<bool> {
  BikeLiveService({
    this.freshWindow = kBikeLiveFreshWindow,
    this.enterFrames = kBikeLiveEnterFrames,
  });

  final Duration freshWindow;
  final int enterFrames;

  bool _connected = false;
  bool _live = false;
  int _fresh = 0;
  Timer? _staleTimer;
  final List<StreamSubscription<Object?>> _subs = [];
  bool _disposed = false;

  /// The BLE link is up (as last reported).
  bool get connected => _connected;

  @override
  bool get value => _live;

  /// True while the link is up and fresh frames keep arriving.
  bool get bikeLive => _live;

  /// Starts listening. [frames] emits once per valid telemetry frame.
  void attach({
    required Stream<bool> connection,
    required Stream<Object?> frames,
    bool initiallyConnected = false,
  }) {
    _connected = initiallyConnected;
    _subs.add(connection.listen(onConnection));
    _subs.add(frames.listen((_) => onFrame()));
  }

  void onConnection(bool connected) {
    _connected = connected;
    if (!connected) _drop();
  }

  void onFrame() {
    if (_disposed || !_connected) return;
    _fresh++;
    _staleTimer?.cancel();
    _staleTimer = Timer(freshWindow, _drop);
    if (_fresh >= enterFrames) _set(true);
  }

  void _drop() {
    _staleTimer?.cancel();
    _staleTimer = null;
    _fresh = 0;
    _set(false);
  }

  void _set(bool live) {
    if (_live == live || _disposed) return;
    _live = live;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _staleTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    super.dispose();
  }
}

/// What the auto ride session needs from the recorder side.
abstract interface class RideSessionPort {
  bool get isRecording;

  /// Id of the session being recorded, null when none is.
  String? get sessionId;

  /// Starts a session without the Record form (last-used metadata).
  Future<void> startAuto();

  Future<void> stop();
}

/// Drives the ride session from [bikeLive] (D-148 item 3): start when live,
/// stop after [grace] of not live. Only a session it started itself is
/// stopped; a manual session is never touched, and a session the rider stopped
/// by hand is not restarted until the next live edge.
class AutoRideSession {
  AutoRideSession({
    required this.bikeLive,
    required this.session,
    this.grace = kRideSessionGrace,
  }) {
    bikeLive.addListener(_onChange);
    _onChange();
  }

  final ValueListenable<bool> bikeLive;
  final RideSessionPort session;
  final Duration grace;

  Timer? _graceTimer;
  final ValueNotifier<bool> _rideActive = ValueNotifier<bool>(false);

  /// The session this driver started; another id is one the rider started.
  String? _ourSession;
  bool _busy = false;
  bool _disposed = false;

  /// True from the live edge until [grace] after the data stopped: the span
  /// of one ride. The automatic assistant switch follows it (D-148 amendment),
  /// so it reuses this grace instead of a timer of its own.
  ValueListenable<bool> get rideActive => _rideActive;

  /// True while a session started by this driver may still be running.
  bool get ownsSession =>
      _ourSession != null && _ourSession == session.sessionId;

  void _onChange() {
    if (bikeLive.value) {
      _graceTimer?.cancel();
      _graceTimer = null;
      _rideActive.value = true;
      unawaited(_startIfNeeded());
    } else if (_rideActive.value && _graceTimer == null) {
      _graceTimer = Timer(grace, () {
        _graceTimer = null;
        _rideActive.value = false;
        unawaited(_stopIfOurs());
      });
    }
  }

  Future<void> _startIfNeeded() async {
    if (_busy || _disposed || session.isRecording) return;
    _busy = true;
    try {
      await session.startAuto();
      _ourSession = session.sessionId;
    } catch (_) {
      // A failed start leaves the manual button available; try again on the
      // next live edge.
      _ourSession = null;
    } finally {
      _busy = false;
    }
  }

  Future<void> _stopIfOurs() async {
    if (_disposed || bikeLive.value) return;
    final ours = ownsSession;
    _ourSession = null;
    if (!ours) return;
    try {
      await session.stop();
    } catch (_) {
      // Already stopped by hand.
    }
    // The bike came back while the files were being closed.
    if (bikeLive.value) await _startIfNeeded();
  }

  void dispose() {
    _disposed = true;
    _graceTimer?.cancel();
    bikeLive.removeListener(_onChange);
    _rideActive.dispose();
  }
}
