import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/models/session_meta.dart';
import 'package:vehicle_mobile/services/app_update/app_update_port.dart';
import 'package:vehicle_mobile/services/session_recorder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(ChannelAppUpdatePort.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<Object?> recordedVersion() async {
    final tmp = await Directory.systemTemp.createTemp('app_version');
    addTearDown(() => tmp.delete(recursive: true));
    final recorder = SessionRecorder(documentsDirProvider: () async => tmp);
    await recorder.start(const SessionMeta(sessionId: '', createdUtc: ''));
    final meta = File('${recorder.sessionDir!.path}/meta.json');
    await recorder.stop();
    return (jsonDecode(await meta.readAsString()) as Map)['app_version'];
  }

  test('kAppVersion follows pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(kAppVersion, line.split(RegExp(r'\s+'))[1]);
  });

  test('a recording names the installed build', () async {
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
              'versionName' => '0.7.1',
              'versionCode' => 412,
              _ => null,
            });
    expect(await recordedVersion(), '0.7.1+412');
  });

  test('without the Android shell the source version is recorded', () async {
    expect(await recordedVersion(), kAppVersion);
  });

  test('a session without a version is not given the current one', () {
    final meta = SessionMeta.fromJson(
        const {'session_id': 's', 'created_utc': '2026-01-01T00:00:00Z'});
    expect(meta.appVersion, 'unknown');
  });
}
