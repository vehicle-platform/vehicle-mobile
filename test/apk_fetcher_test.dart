import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/services/app_update/apk_fetcher.dart';
import 'package:vehicle_mobile/services/app_update/apk_fetcher_io.dart';
import 'package:vehicle_mobile/services/app_update/app_release.dart';

const _base = 'https://vehicle.example.test';

AppRelease releaseFor(List<int> bytes, {int? size, String? hash}) => AppRelease(
      versionCode: 12,
      versionName: '0.7.0',
      sha256: hash ?? crypto.sha256.convert(bytes).toString(),
      size: size ?? bytes.length,
      downloadPath: '/app-releases/android/12.apk',
    );

void main() {
  late Directory dir;
  final bytes = utf8.encode('pretend this is an apk' * 100);

  setUp(() => dir = Directory.systemTemp.createTempSync('apk_fetcher_'));
  tearDown(() => dir.deleteSync(recursive: true));

  IoApkFetcher fetcher(http.Client client) =>
      IoApkFetcher(httpClient: client, cacheDir: () async => dir);

  test('download streams to the cache with progress and bearer token',
      () async {
    late http.BaseRequest seen;
    final f = fetcher(MockClient.streaming((request, body) async {
      seen = request;
      return http.StreamedResponse(
          Stream.fromIterable([
            bytes.sublist(0, 500),
            bytes.sublist(500),
          ]),
          200,
          contentLength: bytes.length);
    }));
    final progress = <double>[];
    final r = await f.download(
        baseUrl: _base,
        token: 'tok',
        release: releaseFor(bytes),
        onProgress: progress.add);
    expect(r.path, isNotNull);
    expect(File(r.path!).readAsBytesSync(), bytes);
    expect(progress.last, 1.0);
    expect(progress.first, lessThan(1.0));
    expect(seen.url.toString(), '$_base/app-releases/android/12.apk');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(await f.verify(r.path!, releaseFor(bytes)), ApkVerdict.ok);
    expect(File(r.path!).existsSync(), isTrue);
  });

  test('401 and 500 and network errors are reported, no file is left',
      () async {
    for (final (status, error) in [
      (401, ApkFetchError.unauthorized),
      (500, ApkFetchError.server),
    ]) {
      final f = fetcher(MockClient.streaming((request, body) async =>
          http.StreamedResponse(const Stream.empty(), status)));
      final r = await f.download(
          baseUrl: _base,
          token: 't',
          release: releaseFor(bytes),
          onProgress: (_) {});
      expect(r.error, error);
    }
    final down = fetcher(MockClient.streaming(
        (request, body) async => throw http.ClientException('down')));
    final r = await down.download(
        baseUrl: _base,
        token: 't',
        release: releaseFor(bytes),
        onProgress: (_) {});
    expect(r.error, ApkFetchError.unreachable);
    expect(Directory('${dir.path}/app_update').listSync().whereType<File>(),
        isEmpty);
  });

  test('a transfer that stalls fails as unreachable and leaves no file',
      () async {
    final body = StreamController<List<int>>();
    addTearDown(body.close);
    final f = IoApkFetcher(
        httpClient: MockClient.streaming((request, _) async =>
            http.StreamedResponse(body.stream, 200,
                contentLength: bytes.length)),
        cacheDir: () async => dir,
        stallTimeout: const Duration(milliseconds: 50));
    body.add(bytes.sublist(0, 500));
    final r = await f.download(
        baseUrl: _base,
        token: 't',
        release: releaseFor(bytes),
        onProgress: (_) {});
    expect(r.error, ApkFetchError.unreachable);
    expect(Directory('${dir.path}/app_update').listSync(), isEmpty);
  });

  test('a SHA-256 mismatch is rejected and the file is deleted', () async {
    final f = fetcher(MockClient.streaming((request, body) async =>
        http.StreamedResponse(Stream.value(bytes), 200,
            contentLength: bytes.length)));
    final release = releaseFor(bytes, hash: 'b' * 64);
    final r = await f.download(
        baseUrl: _base, token: 't', release: release, onProgress: (_) {});
    expect(r.path, isNotNull);
    expect(await f.verify(r.path!, release), ApkVerdict.hashMismatch);
    expect(File(r.path!).existsSync(), isFalse);
  });

  test('a size mismatch is rejected and the file is deleted', () async {
    final f = fetcher(MockClient.streaming((request, body) async =>
        http.StreamedResponse(Stream.value(bytes), 200,
            contentLength: bytes.length)));
    final release = releaseFor(bytes, size: bytes.length + 1);
    final r = await f.download(
        baseUrl: _base, token: 't', release: release, onProgress: (_) {});
    expect(await f.verify(r.path!, release), ApkVerdict.sizeMismatch);
    expect(File(r.path!).existsSync(), isFalse);
  });

  test('verify of a missing file says missing and delete never throws',
      () async {
    final f = fetcher(MockClient.streaming((request, body) async =>
        http.StreamedResponse(const Stream.empty(), 200)));
    expect(await f.verify('${dir.path}/nope.apk', releaseFor(bytes)),
        ApkVerdict.missing);
    await f.delete('${dir.path}/nope.apk');
  });

  test('plain http to a public host never sends the token', () async {
    var called = false;
    final f = fetcher(MockClient.streaming((request, body) async {
      called = true;
      return http.StreamedResponse(const Stream.empty(), 200);
    }));
    final r = await f.download(
        baseUrl: 'http://vehicle.example.test',
        token: 't',
        release: releaseFor(bytes),
        onProgress: (_) {});
    expect(r.path, isNull);
    expect(called, isFalse);
  });
}
