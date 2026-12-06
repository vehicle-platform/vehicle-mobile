import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result of the native `install` call: the session was committed (the system
/// now asks the user to confirm), or it failed with a short reason.
class InstallStart {
  const InstallStart({this.ok = false, this.error});

  final bool ok;
  final String? error;

  factory InstallStart.fromMap(Object? raw) {
    if (raw is! Map) return const InstallStart(error: 'no answer');
    return InstallStart(ok: raw['ok'] == true, error: raw['error'] as String?);
  }
}

/// A `PackageInstaller` status pushed from Kotlin after the commit.
class InstallStatus {
  const InstallStatus({required this.code, this.message});

  /// `PackageInstaller.STATUS_*`.
  final int code;
  final String? message;

  static const int pendingUserAction = -1;
  static const int success = 0;
  static const int failureAborted = 3;

  /// The system is waiting for the user to confirm.
  bool get pending => code == pendingUserAction;
  bool get succeeded => code == success;

  /// The user dismissed the confirmation dialog.
  bool get aborted => code == failureAborted;

  static InstallStatus? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final code = raw['status'];
    if (code is! int) return null;
    final message = raw['message'];
    return InstallStatus(
        code: code, message: message is String ? message : null);
  }
}

/// The native side of the in-app updater (D-153). The real port is the Android
/// method channel `vehicle_mobile/app_update`; tests use a fake.
/// Implementations never throw.
abstract interface class AppUpdatePort {
  /// The installed versionCode, or -1 when unknown.
  Future<int> versionCode();

  /// The installed versionName (e.g. `0.6.0`), or null when unknown.
  Future<String?> versionName();

  /// Installs from this app are allowed (Android 8+ per-app switch).
  Future<bool> canInstall();

  /// Opens the system page for that switch; false when it could not open.
  Future<bool> openInstallSettings();

  /// Copies [path] into a `PackageInstaller` session and commits it.
  Future<InstallStart> install(String path);

  /// Installer statuses after [install] (the confirmation is pending, the
  /// install succeeded or failed).
  Stream<InstallStatus> get statuses;
}

/// Android bridge on the `vehicle_mobile/app_update` channel.
class ChannelAppUpdatePort implements AppUpdatePort {
  ChannelAppUpdatePort({MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel(channelName),
        _supported = supported ?? _isAndroid {
    if (_supported) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'installStatus') {
          final status = InstallStatus.tryParse(call.arguments);
          if (status != null && !_statuses.isClosed) _statuses.add(status);
        }
        return null;
      });
    }
  }

  static const String channelName = 'vehicle_mobile/app_update';

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel _channel;
  final bool _supported;
  final StreamController<InstallStatus> _statuses =
      StreamController<InstallStatus>.broadcast();

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (_) {
      // PlatformException, MissingPluginException or anything else.
      return null;
    }
  }

  @override
  Future<int> versionCode() async {
    final v = await _call<Object?>('versionCode');
    return v is int ? v : -1;
  }

  @override
  Future<String?> versionName() async {
    final v = await _call<Object?>('versionName');
    return v is String && v.isNotEmpty ? v : null;
  }

  @override
  Future<bool> canInstall() async => (await _call<bool>('canInstall')) == true;

  @override
  Future<bool> openInstallSettings() async =>
      (await _call<bool>('openInstallSettings')) == true;

  @override
  Future<InstallStart> install(String path) async {
    if (!_supported) return const InstallStart(error: 'not Android');
    return InstallStart.fromMap(
        await _call<Object?>('install', {'path': path}));
  }

  @override
  Stream<InstallStatus> get statuses => _statuses.stream;
}
