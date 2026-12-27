import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:vehicle_mobile/services/app_update/apk_fetcher.dart';
import 'package:vehicle_mobile/services/app_update/app_release.dart';
import 'package:vehicle_mobile/services/authed_json_client.dart';
import 'package:vehicle_mobile/services/http_client_factory.dart';
import 'package:vehicle_mobile/services/token_guard.dart';

/// Longest wait for the answer and between two chunks: a transfer that stalls
/// (Wi-Fi lost, no reset) fails and can be tried again. A slow one may take as
/// long as it needs.
const Duration apkStallTimeout = Duration(seconds: 60);

/// `dart:io` [ApkFetcher]: streams the APK into `<cache>/app_update/`.
class IoApkFetcher implements ApkFetcher {
  IoApkFetcher(
      {http.Client? httpClient,
      Future<Directory> Function()? cacheDir,
      this.stallTimeout = apkStallTimeout})
      : _http = httpClient ??
            createHttpClient(connectTimeout: const Duration(seconds: 10)),
        _cacheDir = cacheDir ?? getTemporaryDirectory;

  final http.Client _http;
  final Future<Directory> Function() _cacheDir;
  final Duration stallTimeout;

  @override
  Future<ApkFetchResult> download({
    required String baseUrl,
    required String token,
    required AppRelease release,
    required void Function(double progress) onProgress,
  }) async {
    if (tokenSendRefusal(baseUrl) != null) {
      return const ApkFetchResult.failed(ApkFetchError.server);
    }
    File? part;
    try {
      final dir = Directory('${(await _cacheDir()).path}/app_update');
      // Older downloads (also half-finished ones) are never reused.
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      part = File('${dir.path}/${release.versionCode}.apk.part');
      final request = http.Request(
          'GET', AuthedJsonClient.buildUri(baseUrl, release.downloadPath))
        ..headers['Authorization'] = 'Bearer $token';
      final response = await _http.send(request).timeout(stallTimeout);
      if (response.statusCode != 200) {
        // Drain so the connection is released.
        unawaited(response.stream.drain<void>().catchError((_) {}));
        return ApkFetchResult.failed(response.statusCode == 401
            ? ApkFetchError.unauthorized
            : ApkFetchError.server);
      }
      final total = response.contentLength ?? release.size;
      var received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in response.stream.timeout(stallTimeout)) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress((received / total).clamp(0.0, 1.0));
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      final done = File('${dir.path}/${release.versionCode}.apk');
      await part.rename(done.path);
      onProgress(1);
      return ApkFetchResult.file(done.path);
    } on TimeoutException {
      await _quiet(part);
      return const ApkFetchResult.failed(ApkFetchError.unreachable);
    } on FileSystemException {
      await _quiet(part);
      return const ApkFetchResult.failed(ApkFetchError.storage);
    } catch (error) {
      await _quiet(part);
      return ApkFetchResult.failed(isNetworkError(error)
          ? ApkFetchError.unreachable
          : ApkFetchError.server);
    }
  }

  @override
  Future<ApkVerdict> verify(String path, AppRelease release) async {
    final file = File(path);
    try {
      if (!await file.exists()) return ApkVerdict.missing;
      if (await file.length() != release.size) {
        await delete(path);
        return ApkVerdict.sizeMismatch;
      }
      final digest = await crypto.sha256.bind(file.openRead()).first;
      if (digest.toString().toLowerCase() != release.sha256.toLowerCase()) {
        await delete(path);
        return ApkVerdict.hashMismatch;
      }
      return ApkVerdict.ok;
    } catch (_) {
      await delete(path);
      return ApkVerdict.missing;
    }
  }

  @override
  Future<void> delete(String path) => _quiet(File(path));

  Future<void> _quiet(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort.
    }
  }
}
