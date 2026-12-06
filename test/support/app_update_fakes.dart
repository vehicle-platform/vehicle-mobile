import 'dart:async';

import 'package:vehicle_mobile/services/app_update/apk_fetcher.dart';
import 'package:vehicle_mobile/services/app_update/app_release.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';

class FakePort implements AppUpdatePort {
  int installed = 7;
  bool allowed = true;
  InstallStart installResult = const InstallStart(ok: true);
  final calls = <String>[];
  final _statuses = StreamController<InstallStatus>.broadcast();

  @override
  Future<int> versionCode() async => installed;

  /// Installed versionName the fake reports (null = unknown).
  String? name = '0.6.0';

  @override
  Future<String?> versionName() async => name;

  @override
  Future<bool> canInstall() async {
    calls.add('canInstall');
    return allowed;
  }

  @override
  Future<bool> openInstallSettings() async {
    calls.add('openInstallSettings');
    return true;
  }

  @override
  Future<InstallStart> install(String path) async {
    calls.add('install:$path');
    return installResult;
  }

  @override
  Stream<InstallStatus> get statuses => _statuses.stream;

  void push(InstallStatus s) => _statuses.add(s);
}

class FakeFetcher implements ApkFetcher {
  ApkFetchResult result = const ApkFetchResult.file('/cache/12.apk');
  ApkVerdict verdict = ApkVerdict.ok;
  final calls = <String>[];

  @override
  Future<ApkFetchResult> download({
    required String baseUrl,
    required String token,
    required AppRelease release,
    required void Function(double progress) onProgress,
  }) async {
    calls.add('download');
    onProgress(0.5);
    return result;
  }

  @override
  Future<ApkVerdict> verify(String path, AppRelease release) async {
    calls.add('verify');
    return verdict;
  }

  @override
  Future<void> delete(String path) async => calls.add('delete:$path');
}
