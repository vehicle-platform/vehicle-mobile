import 'package:vehicle_mobile/services/app_update/app_release.dart';
import 'package:vehicle_mobile/services/authed_json_client.dart';

const Duration appUpdateConnectTimeout = Duration(seconds: 10);
const Duration appUpdateTotalTimeout = Duration(seconds: 20);

enum AppUpdateLookup {
  /// 200 with a release record.
  release,

  /// 404 `{"detail":"no release"}`, or the FastAPI 404 "Not Found" of an older
  /// server without the route: both mean "no update".
  noRelease,

  /// 401: the session ended (also reported on `AuthEvents`).
  unauthorized,

  unreachable,

  /// Any other status, a malformed body or a refused token send.
  failed,
}

class AppUpdateLookupResult {
  const AppUpdateLookupResult(this.outcome, {this.release, this.message});

  final AppUpdateLookup outcome;
  final AppRelease? release;
  final String? message;
}

/// Client of `GET /app-releases/android/latest` (D-153). Any principal's
/// bearer token is accepted. The APK itself is fetched by `ApkFetcher`.
class AppUpdateClient {
  AppUpdateClient({AuthedJsonClient? transport})
      : _transport = transport ??
            AuthedJsonClient(
                connectTimeout: appUpdateConnectTimeout,
                totalTimeout: appUpdateTotalTimeout);

  final AuthedJsonClient _transport;

  static const String latestPath = '/app-releases/android/latest';

  Future<AppUpdateLookupResult> latest(
      {required String baseUrl, required String token}) async {
    final r = await _transport.call<AppRelease>(
      'GET',
      baseUrl,
      token,
      latestPath,
      parse: AppRelease.tryParse,
    );
    if (r.ok) {
      return AppUpdateLookupResult(AppUpdateLookup.release, release: r.value);
    }
    if (r.unreachable) {
      return AppUpdateLookupResult(AppUpdateLookup.unreachable,
          message: r.message);
    }
    return switch (r.statusCode) {
      404 => const AppUpdateLookupResult(AppUpdateLookup.noRelease),
      401 => const AppUpdateLookupResult(AppUpdateLookup.unauthorized),
      _ => AppUpdateLookupResult(AppUpdateLookup.failed, message: r.message),
    };
  }
}
