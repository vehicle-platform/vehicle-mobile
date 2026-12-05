/// One app release record of vehicle-server (`GET /app-releases/android/latest`,
/// D-153, PROVISIONAL).
class AppRelease {
  const AppRelease({
    required this.versionCode,
    required this.versionName,
    required this.sha256,
    required this.size,
    required this.downloadPath,
    this.notes,
    this.uploadedUtc,
  });

  final int versionCode;
  final String versionName;

  /// Lower-case hex SHA-256 of the APK.
  final String sha256;

  /// APK size in bytes.
  final int size;

  /// Server path of the APK, e.g. `/app-releases/android/12.apk`.
  final String downloadPath;

  final String? notes;
  final String? uploadedUtc;

  /// The record of a 200 body, or `null` when it is malformed. Only the
  /// platform `android`, a positive version code and size, a 64-digit hex hash
  /// and a download path under `/app-releases/` are accepted: the path is
  /// appended to the active host, so it must never point elsewhere.
  static AppRelease? tryParse(Object? json) {
    if (json is! Map) return null;
    final platform = json['platform'];
    if (platform != null && platform != 'android') return null;
    final code = _asInt(json['version_code']);
    final name = json['version_name'];
    final hash = json['sha256'];
    final size = _asInt(json['size']);
    final path = json['download_path'];
    if (code == null || code <= 0) return null;
    if (name is! String || name.isEmpty) return null;
    if (hash is! String || !_hex64.hasMatch(hash)) return null;
    if (size == null || size <= 0) return null;
    if (path is! String ||
        !path.startsWith('/app-releases/') ||
        path.contains('..') ||
        path.contains('://')) {
      return null;
    }
    final notes = json['notes'];
    final uploaded = json['uploaded_utc'];
    return AppRelease(
      versionCode: code,
      versionName: name,
      sha256: hash.toLowerCase(),
      size: size,
      downloadPath: path,
      notes: notes is String && notes.trim().isNotEmpty ? notes.trim() : null,
      uploadedUtc: uploaded is String ? uploaded : null,
    );
  }

  /// True when this release is newer than the installed [installedCode]. An
  /// unknown installed version (negative) never offers an update.
  bool isNewerThan(int installedCode) =>
      installedCode >= 0 && versionCode > installedCode;

  static final RegExp _hex64 = RegExp(r'^[0-9a-fA-F]{64}$');

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is double && v == v.truncateToDouble()) return v.toInt();
    return null;
  }
}
