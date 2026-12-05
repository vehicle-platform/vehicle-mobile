import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Result of one native switch or restore call.
class AssistantSwitchResult {
  const AssistantSwitchResult(
      {this.ok = true, this.changed = false, this.error});

  final bool ok;
  final bool changed;
  final String? error;

  factory AssistantSwitchResult.fromMap(Object? raw) {
    if (raw is! Map) {
      return const AssistantSwitchResult(ok: false, error: 'no answer');
    }
    return AssistantSwitchResult(
      ok: raw['ok'] == true,
      changed: raw['changed'] == true,
      error: raw['error'] as String?,
    );
  }
}

/// What the phone's assistant settings look like right now.
class AssistantSwitchStatus {
  const AssistantSwitchStatus({
    this.available = false,
    this.current,
    this.stored,
    this.ours = false,
    this.packageName,
  });

  /// `WRITE_SECURE_SETTINGS` is granted.
  final bool available;

  /// The component the `assistant` setting names now.
  final String? current;

  /// The assistant remembered for the restore, if any.
  final String? stored;

  /// The current assistant is this app.
  final bool ours;

  /// The app's runtime package name (for the adb command).
  final String? packageName;

  factory AssistantSwitchStatus.fromMap(Object? raw) {
    if (raw is! Map) return const AssistantSwitchStatus();
    return AssistantSwitchStatus(
      available: raw['available'] == true,
      current: raw['current'] as String?,
      stored: raw['stored'] as String?,
      ours: raw['ours'] == true,
      packageName: raw['package'] as String?,
    );
  }
}

/// The native side of the automatic assistant switch (D-148 amendment). The
/// real port is the Android method channel; tests use a fake. Implementations
/// never throw.
abstract interface class AssistantSwitchPort {
  Future<bool> available();
  Future<AssistantSwitchResult> switchToUs();
  Future<AssistantSwitchResult> restore();
  Future<AssistantSwitchStatus> status();
}

/// Android bridge on the `vehicle_mobile/dispatch` channel.
class ChannelAssistantSwitchPort implements AssistantSwitchPort {
  ChannelAssistantSwitchPort({MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel(channelName),
        _supported = supported ?? _isAndroid;

  static const String channelName = 'vehicle_mobile/dispatch';

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel _channel;
  final bool _supported;

  Future<T?> _call<T>(String method) async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<T>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> available() async => (await _call<bool>('available')) == true;

  @override
  Future<AssistantSwitchResult> switchToUs() async => _result('switchToUs');

  @override
  Future<AssistantSwitchResult> restore() async => _result('restore');

  Future<AssistantSwitchResult> _result(String method) async {
    if (!_supported) {
      return const AssistantSwitchResult(ok: false, error: 'not Android');
    }
    final raw = await _call<Object?>(method);
    return AssistantSwitchResult.fromMap(raw);
  }

  @override
  Future<AssistantSwitchStatus> status() async =>
      AssistantSwitchStatus.fromMap(await _call<Object?>('status'));
}

/// The "switch the default assistant automatically while riding" setting
/// (default on) plus the last error the policy saw, for the Settings status
/// line. One shared instance, so Settings and the policy see the same value.
class AssistantSwitchSettings extends ChangeNotifier
    implements ValueListenable<bool> {
  AssistantSwitchSettings();

  static final AssistantSwitchSettings shared = AssistantSwitchSettings();

  static const String key = 'settings.auto_assistant_switch';

  bool _enabled = true;
  String? _lastError;

  @override
  bool get value => _enabled;

  String? get lastError => _lastError;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(key) ?? true;
    } catch (_) {
      _enabled = true;
    }
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // Kept in memory for this run.
    }
  }

  void reportError(String? error) {
    if (_lastError == error) return;
    _lastError = error;
    notifyListeners();
  }
}

/// Switches the default assistant to this app for the length of a ride and
/// gives it back afterwards (D-148 amendment, PROVISIONAL).
///
/// [rideActive] is `AutoRideSession.rideActive`: true from the live edge until
/// the 60 s grace after the data stopped, so the policy needs no timer of its
/// own. Calls are serialised; nothing throws; with the setting off or the
/// permission missing no switch or restore call is made. The dispatcher stays
/// the safety net whatever happens here.
class AssistantSwitchPolicy {
  AssistantSwitchPolicy({
    required this.rideActive,
    required this.port,
    AssistantSwitchSettings? settings,
  }) : settings = settings ?? AssistantSwitchSettings.shared;

  final ValueListenable<bool> rideActive;
  final AssistantSwitchPort port;
  final AssistantSwitchSettings settings;

  Future<void> _queue = Future<void>.value();
  bool _switched = false;
  bool _started = false;
  bool _disposed = false;
  bool _lastEnabled = true;

  /// True while this run has switched the assistant and not restored it yet.
  bool get switched => _switched;

  /// Loads the setting, attaches the listeners and applies the state once.
  /// At app start the bike is not live, so this restores a switch left behind
  /// by a crash mid-ride.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    await settings.load();
    if (_disposed) return;
    _lastEnabled = settings.value;
    rideActive.addListener(_onChange);
    settings.addListener(_onSettings);
    await _enqueue(startup: true);
  }

  void _onChange() => unawaited(_enqueue());

  void _onSettings() {
    final enabled = settings.value;
    final turnedOff = _lastEnabled && !enabled;
    _lastEnabled = enabled;
    unawaited(_enqueue(forceRestore: turnedOff));
  }

  Future<void> _enqueue({bool startup = false, bool forceRestore = false}) {
    _queue = _queue.then((_) => _apply(startup, forceRestore));
    return _queue;
  }

  Future<void> _apply(bool startup, bool forceRestore) async {
    if (_disposed) return;
    try {
      final enabled = settings.value;
      final wantOurs = enabled && rideActive.value;
      if (!enabled && !forceRestore) return;
      if (!await port.available()) return;
      if (wantOurs) {
        if (_switched) return;
        final r = await port.switchToUs();
        if (r.ok) {
          _switched = true;
          settings.reportError(null);
        } else {
          settings.reportError(r.error ?? 'switch failed');
        }
      } else if (_switched || startup || forceRestore) {
        final r = await port.restore();
        if (r.ok) {
          _switched = false;
          settings.reportError(null);
        } else {
          settings.reportError(r.error ?? 'restore failed');
        }
      }
    } catch (e) {
      settings.reportError(e.toString());
    }
  }

  void dispose() {
    _disposed = true;
    rideActive.removeListener(_onChange);
    settings.removeListener(_onSettings);
  }
}
