import 'package:vehicle_mobile/services/app_update/app_release.dart';

enum ApkVerdict {
  ok,

  /// The file length differs from the release record.
  sizeMismatch,

  /// The SHA-256 differs from the release record.
  hashMismatch,

  /// The file is gone.
  missing,
}

/// Why a download did not produce a file.
enum ApkFetchError { unreachable, unauthorized, server, storage }

class ApkFetchResult {
  const ApkFetchResult.file(String this.path) : error = null;
  const ApkFetchResult.failed(ApkFetchError this.error) : path = null;

  final String? path;
  final ApkFetchError? error;
}

/// Downloads and checks the APK (the `dart:io` implementation lives in
/// `apk_fetcher_io.dart`, so the web build never sees it).
abstract interface class ApkFetcher {
  /// Streams `GET <baseUrl><release.downloadPath>` with the bearer [token] into
  /// the app cache and reports progress 0..1 through [onProgress].
  Future<ApkFetchResult> download({
    required String baseUrl,
    required String token,
    required AppRelease release,
    required void Function(double progress) onProgress,
  });

  /// Checks size and SHA-256 of [path] against [release]; on a mismatch the
  /// file is deleted.
  Future<ApkVerdict> verify(String path, AppRelease release);

  /// Deletes [path] if it exists; never throws.
  Future<void> delete(String path);
}
