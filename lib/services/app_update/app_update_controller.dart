import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/app_update/apk_fetcher.dart';
import 'package:vehicle_mobile/services/app_update/app_release.dart';
import 'package:vehicle_mobile/services/app_update/app_update_client.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';

/// How often the foreground app asks the server for a new release.
const Duration kAppUpdateInterval = Duration(hours: 6);

enum AppUpdateFailure {
  unreachable,
  unauthorized,
  server,
  storage,
  sizeMismatch,
  hashMismatch,
  installFailed,
}

sealed class AppUpdateState {
  const AppUpdateState();
}

/// Nothing to show. [upToDate] is true after a check that found no newer
/// release.
class AppUpdateIdle extends AppUpdateState {
  const AppUpdateIdle({this.upToDate = false});
  final bool upToDate;
}

class AppUpdateChecking extends AppUpdateState {
  const AppUpdateChecking();
}

class AppUpdateAvailable extends AppUpdateState {
  const AppUpdateAvailable(this.release);
  final AppRelease release;
}

class AppUpdateDownloading extends AppUpdateState {
  const AppUpdateDownloading(this.release, this.progress);
  final AppRelease release;

  /// 0..1.
  final double progress;
}

class AppUpdateVerifying extends AppUpdateState {
  const AppUpdateVerifying(this.release);
  final AppRelease release;
}

/// Verified file handed to the installer; the system confirmation dialog is
/// up or about to be.
class AppUpdateReadyToInstall extends AppUpdateState {
  const AppUpdateReadyToInstall(this.release, this.path);
  final AppRelease release;
  final String path;
}

/// Installs from this app are not allowed yet; the user must switch it on once
/// in the system settings.
class AppUpdateNeedsPermission extends AppUpdateState {
  const AppUpdateNeedsPermission(this.release);
  final AppRelease release;
}

class AppUpdateError extends AppUpdateState {
  const AppUpdateError(this.failure, {this.release, this.detail});
  final AppUpdateFailure failure;

  /// The release the failed step was about, when there was one (retry).
  final AppRelease? release;
  final String? detail;
}

/// The in-app updater (D-153, PROVISIONAL): asks vehicle-server for the newest
/// release, downloads it, verifies size and SHA-256 and hands it to the
/// installer. Android always asks the user to confirm the install.
///
/// Checks run once at start, then every [interval] while the app is in the
/// foreground, and on demand. Nothing is checked, shown or started while the
/// bike is moving (riding mode, D-151): a check waits until the bike stops.
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({
    required this.port,
    required this.fetcher,
    AppUpdateClient? client,
    AppSettingsStore settingsStore = const AppSettingsStore(),
    this.interval = kAppUpdateInterval,
    DateTime Function()? now,
  })  : client = client ?? AppUpdateClient(),
        _settingsStore = settingsStore,
        _now = now ?? DateTime.now;

  final AppUpdatePort port;
  final ApkFetcher fetcher;
  final AppUpdateClient client;
  final Duration interval;
  final AppSettingsStore _settingsStore;
  final DateTime Function() _now;

  AppUpdateState _state = const AppUpdateIdle();
  int _installed = -1;
  DateTime? _lastCheck;
  bool _checkWanted = false;
  bool _starting = false;
  bool _foreground = true;
  bool _started = false;
  bool _disposed = false;
  Timer? _timer;
  StreamSubscription<InstallStatus>? _statusSub;
  ValueListenable<bool>? _moving;
  Completer<void>? _stopWaiter;

  AppUpdateState get state => _state;

  /// Installed versionCode, -1 until [start] or a check read it.
  int get installedVersionCode => _installed;

  /// Installed versionName, null until [start] read it (or unknown).
  String? get installedVersionName => _installedName;
  String? _installedName;

  DateTime? get lastCheck => _lastCheck;

  /// The bike is moving (riding mode): nothing is shown or started.
  bool get moving => _moving?.value ?? false;

  /// The shell shows its small indicator: a release is available, the bike is
  /// stopped.
  bool get indicatorVisible => !moving && _state is AppUpdateAvailable;

  /// Watches the RideMotion state; a check wanted while moving runs when the
  /// bike stops.
  set movingSource(ValueListenable<bool>? source) {
    _moving?.removeListener(_onMovingChanged);
    _moving = source;
    source?.addListener(_onMovingChanged);
    if (source != null) _releaseStopWaiter();
    notifyListeners();
  }

  /// Reads the installed version, runs the first check and starts the 6 h
  /// timer. Idempotent.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _statusSub = port.statuses.listen(_onInstallStatus);
    _timer = Timer.periodic(interval, (_) {
      if (_foreground) unawaited(check());
    });
    _installed = await port.versionCode();
    _installedName = await port.versionName();
    await check();
  }

  /// Stops the timer and the status listener (the shell went away, e.g. after
  /// a sign-out). [start] may run again.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _statusSub?.cancel();
    _statusSub = null;
    _started = false;
  }

  /// The app went to the background or came back. On return an overdue check
  /// runs, and a permission the user just granted is picked up.
  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!foreground) return;
    unawaited(_recheckPermission());
    if (!_started) return;
    final last = _lastCheck;
    if (last == null || _now().difference(last) >= interval) {
      unawaited(check());
    }
  }

  /// Asks the server for the newest release. [manual] checks (Settings) show
  /// "up to date" and the errors; automatic ones stay quiet on a failure.
  Future<void> check({bool manual = false}) async {
    if (_disposed || _busy) return;
    if (moving) {
      _checkWanted = true;
      return;
    }
    _checkWanted = false;
    final before = _state;
    // A quiet (automatic) failure keeps what was shown before the check.
    final quiet = before is AppUpdateChecking ? const AppUpdateIdle() : before;
    _set(const AppUpdateChecking());
    if (_installed < 0) _installed = await port.versionCode();
    AppSettings settings;
    try {
      settings = await _settingsStore.load();
    } catch (_) {
      _set(quiet);
      return;
    }
    final base = settings.serverBaseUrl;
    final token = settings.apiToken;
    if (base == null || token == null || token.isEmpty) {
      _set(const AppUpdateIdle());
      return;
    }
    final result = await client.latest(baseUrl: base, token: token);
    _lastCheck = _now();
    if (_disposed) return;
    switch (result.outcome) {
      case AppUpdateLookup.release:
        final release = result.release!;
        _set(release.isNewerThan(_installed)
            ? AppUpdateAvailable(release)
            : const AppUpdateIdle(upToDate: true));
      case AppUpdateLookup.noRelease:
        _set(const AppUpdateIdle(upToDate: true));
      case AppUpdateLookup.unauthorized:
        _set(manual
            ? const AppUpdateError(AppUpdateFailure.unauthorized)
            : quiet);
      case AppUpdateLookup.unreachable:
        _set(manual
            ? const AppUpdateError(AppUpdateFailure.unreachable)
            : quiet);
      case AppUpdateLookup.failed:
        _set(manual
            ? AppUpdateError(AppUpdateFailure.server, detail: result.message)
            : quiet);
    }
  }

  /// Downloads, verifies and installs the release the state names (from
  /// available, needs-permission or a failed attempt). Does nothing while the
  /// bike is moving; a ride that starts during the download delays the install
  /// until the bike stops.
  Future<void> startUpdate() async {
    if (_disposed || moving) return;
    final release = _releaseOf(_state);
    if (release == null || _busy) return;
    // Busy from the first tap on: a second one would start a second download,
    // which deletes the file of the first.
    _starting = true;
    final String? base;
    final String? token;
    try {
      if (!await port.canInstall()) {
        _set(AppUpdateNeedsPermission(release));
        return;
      }
      final settings = await _settingsStore.load();
      base = settings.serverBaseUrl;
      token = settings.apiToken;
      if (base == null || token == null || token.isEmpty) {
        _set(AppUpdateError(AppUpdateFailure.unauthorized, release: release));
        return;
      }
      _set(AppUpdateDownloading(release, 0));
    } catch (_) {
      _set(AppUpdateError(AppUpdateFailure.storage, release: release));
      return;
    } finally {
      _starting = false;
    }
    final fetched = await fetcher.download(
      baseUrl: base,
      token: token,
      release: release,
      onProgress: (p) {
        if (_state is AppUpdateDownloading) {
          _set(AppUpdateDownloading(release, p));
        }
      },
    );
    if (_disposed) return;
    final path = fetched.path;
    if (path == null) {
      _set(AppUpdateError(_failureOf(fetched.error!), release: release));
      return;
    }
    _set(AppUpdateVerifying(release));
    final verdict = await fetcher.verify(path, release);
    if (_disposed) return;
    if (verdict != ApkVerdict.ok) {
      // The fetcher already deleted the file.
      _set(AppUpdateError(
          switch (verdict) {
            ApkVerdict.sizeMismatch => AppUpdateFailure.sizeMismatch,
            ApkVerdict.hashMismatch => AppUpdateFailure.hashMismatch,
            _ => AppUpdateFailure.storage,
          },
          release: release));
      return;
    }
    // The download may take minutes: a ride may have started since.
    await _untilStopped();
    if (_disposed) return;
    _set(AppUpdateReadyToInstall(release, path));
    final started = await port.install(path);
    if (_disposed) return;
    if (!started.ok) {
      await fetcher.delete(path);
      _set(AppUpdateError(AppUpdateFailure.installFailed,
          release: release, detail: started.error));
    }
  }

  /// Opens the system page where installs from this app are allowed. False
  /// when it could not be opened.
  Future<bool> openInstallSettings() => port.openInstallSettings();

  Future<void> _recheckPermission() async {
    final s = _state;
    if (s is AppUpdateNeedsPermission && await port.canInstall()) {
      _set(AppUpdateAvailable(s.release));
    }
  }

  void _onInstallStatus(InstallStatus status) {
    final s = _state;
    if (s is! AppUpdateReadyToInstall || status.pending || status.succeeded) {
      return;
    }
    unawaited(fetcher.delete(s.path));
    // Dismissing the system dialog is not an error: the offer stays.
    _set(status.aborted
        ? AppUpdateAvailable(s.release)
        : AppUpdateError(AppUpdateFailure.installFailed,
            release: s.release, detail: status.message));
  }

  Future<void> _untilStopped() async {
    if (moving) await (_stopWaiter ??= Completer<void>()).future;
  }

  void _releaseStopWaiter() {
    if (moving) return;
    _stopWaiter?.complete();
    _stopWaiter = null;
  }

  void _onMovingChanged() {
    _releaseStopWaiter();
    if (!moving && _checkWanted) unawaited(check());
    notifyListeners();
  }

  bool get _busy =>
      _starting ||
      _state is AppUpdateChecking ||
      _state is AppUpdateDownloading ||
      _state is AppUpdateVerifying ||
      _state is AppUpdateReadyToInstall;

  static AppRelease? _releaseOf(AppUpdateState s) => switch (s) {
        AppUpdateAvailable(:final release) => release,
        AppUpdateNeedsPermission(:final release) => release,
        AppUpdateError(:final release) => release,
        _ => null,
      };

  static AppUpdateFailure _failureOf(ApkFetchError e) => switch (e) {
        ApkFetchError.unreachable => AppUpdateFailure.unreachable,
        ApkFetchError.unauthorized => AppUpdateFailure.unauthorized,
        ApkFetchError.server => AppUpdateFailure.server,
        ApkFetchError.storage => AppUpdateFailure.storage,
      };

  void _set(AppUpdateState s) {
    if (_disposed) return;
    _state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _statusSub?.cancel();
    _moving?.removeListener(_onMovingChanged);
    super.dispose();
  }
}
