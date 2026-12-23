import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vehicle_mobile/models/session_meta.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/network_info.dart';
import 'package:vehicle_mobile/services/session_recorder.dart';
import 'package:vehicle_mobile/services/session_recovery.dart';
import 'package:vehicle_mobile/services/session_store.dart';
import 'package:vehicle_mobile/services/session_upload.dart';
import 'package:vehicle_mobile/services/upload_client.dart';

import 'telemetry_data_test.dart' show buildV3Packet;

const _id = '20260927-120000-ab12';
const _telemetry = 'rx_utc_iso,rx_mono_ms,seq,lost_since_prev,raw_hex\n'
    '2026-09-27T12:00:00.000Z,100,7,0,aa\n'
    '2026-09-27T12:00:01.000Z,1100,11,3,bb\n';

const _meta = SessionMeta(
  sessionId: 'placeholder',
  createdUtc: 'placeholder',
  riderName: 'Test',
  riderWeightKg: 78.0,
  extraLoadKg: 0.0,
  ambientTempC: 22.0,
  weather: 'dry',
  tirePressureFrontBar: 2.3,
  tirePressureRearBar: 2.5,
  fuelLevel: 'full',
  vehicleConfig: 'stock',
  conditionLabel: 'healthy',
  routeType: 'urban',
  note: '',
  deviceName: 'test',
  requestedMtu: 185,
);

class _OnWifi implements NetworkInfo {
  @override
  Future<bool?> get isOnWifi async => true;
}

void main() {
  late Directory tempDir;
  late Directory dir;

  File file(String name) => File('${dir.path}/$name');
  Map<String, dynamic> summary() => jsonDecode(file('summary.json').readAsStringSync()) as Map<String, dynamic>;

  /// The files as an app killed during the recording leaves them.
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('session_recovery_test_');
    dir = Directory('${tempDir.path}/sessions/$_id')..createSync(recursive: true);
    file('meta.json').writeAsStringSync('{"session_id":"$_id"}');
    file('telemetry.csv').writeAsStringSync('${_telemetry}2026-09-27T12:00:02.000Z,21');
    file('events.csv').writeAsStringSync('rx_utc_iso,rx_mono_ms,event,detail\n'
        '2026-09-27T12:00:01.500Z,1600,ble_disconnected,\n');
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('drops the half row and writes a summary from the rows that are left', () async {
    await recoverInterruptedSession(dir);

    expect(file('telemetry.csv').readAsStringSync(), _telemetry);
    expect(summary(), {
      'interrupted': true,
      'duration_ms': 1600,
      'packet_count': 2,
      'lost_count': 3,
      'loss_percent': 60.0,
      'first_packet_utc': '2026-09-27T12:00:00.000Z',
      'last_packet_utc': '2026-09-27T12:00:01.000Z',
    });
    expect(file('summary.json.tmp').existsSync(), isFalse);
  });

  test('a finished session is not touched', () async {
    file('summary.json').writeAsStringSync('{"packet_count":3}');
    final before = file('telemetry.csv').readAsStringSync();
    await recoverInterruptedSession(dir);
    expect(summary(), {'packet_count': 3});
    expect(file('telemetry.csv').readAsStringSync(), before);
  });

  test('a summary written halfway is replaced', () async {
    file('summary.json').writeAsStringSync('{"packet_cou');
    await recoverInterruptedSession(dir);
    expect(summary()['packet_count'], 2);
  });

  test('a long tail without a line end is cut, and the zero bytes of a power loss with it', () async {
    file('telemetry.csv').writeAsBytesSync([...utf8.encode(_telemetry), ...List.filled(200000, 0)]);
    await recoverInterruptedSession(dir);
    expect(file('telemetry.csv').readAsStringSync(), _telemetry);
  });

  test('an optional file without a header is deleted, one with rows is kept', () async {
    file('imu.csv').writeAsStringSync('rx_utc');
    file('signals.csv').writeAsStringSync('a,b\n1,2\n');
    await recoverInterruptedSession(dir);
    expect(file('imu.csv').existsSync(), isFalse);
    expect(file('signals.csv').readAsStringSync(), 'a,b\n1,2\n');
  });

  test('sharing includes signals.csv and the recovered summary', () async {
    file('signals.csv').writeAsStringSync('a,b\n1,2\n');
    final files = await SessionStore(documentsDirProvider: () async => tempDir).shareableFiles(_id);
    expect(files.map((f) => f.path.split('/').last),
        ['meta.json', 'telemetry.csv', 'events.csv', 'summary.json', 'signals.csv']);
  });

  test('packets that arrive while the recording stops do not break it', () async {
    final recorder = SessionRecorder(documentsDirProvider: () async => tempDir);
    await recorder.start(_meta);
    recorder.handleRawPacket(buildV3Packet(seq: 1));
    final stopping = recorder.stop();
    recorder.handleRawPacket(buildV3Packet(seq: 2));
    final result = await stopping;
    final rows = File('${recorder.sessionDir!.path}/telemetry.csv').readAsLinesSync().length - 1;
    expect(rows, 1);
    expect(result.packetCount, rows);
    expect(recorder.isRecording, isFalse);
  });

  group('upload', () {
    late List<int> body;
    late SessionUploader uploader;
    const settings = AppSettings(serverBaseUrl: 'http://192.168.1.5:8000', apiToken: 't');

    setUp(() {
      body = [];
      uploader = SessionUploader(
        documentsDirProvider: () async => tempDir,
        networkInfo: _OnWifi(),
        uploadClient: UploadClient(httpClient: MockClient((request) async {
          body = request.bodyBytes;
          return http.Response('', 201);
        })),
      );
    });

    test('an interrupted session is uploaded with a summary', () async {
      final status = await uploader.upload(_id, settings);
      expect(status.state, SessionUploadState.uploaded);
      expect(latin1.decode(body), contains('summary.json'));
      final archive = ZipDecoder().decodeBytes(await buildSessionArchiveBytes(dir));
      expect(archive.files.map((f) => f.name), contains('summary.json'));
    });

    test('the session being recorded is refused and left alone', () async {
      final recorder = SessionRecorder(documentsDirProvider: () async => tempDir);
      final id = (await recorder.start(_meta)).sessionId;
      recorder.handleRawPacket(buildV3Packet());

      final status = await uploader.upload(id, settings);
      expect(status.state, SessionUploadState.failed);
      expect(body, isEmpty);
      await SessionStore(documentsDirProvider: () async => tempDir).shareableFiles(id);
      expect(File('${recorder.sessionDir!.path}/summary.json').existsSync(), isFalse);

      await recorder.stop();
      expect((await uploader.upload(id, settings)).state, SessionUploadState.uploaded);
    });
  });
}
