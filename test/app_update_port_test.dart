import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/services/app_update/app_update_port.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vehicle_mobile/app_update');

  ChannelAppUpdatePort port() =>
      ChannelAppUpdatePort(channel: channel, supported: true);

  void handle(Future<Object?> Function(MethodCall) h) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, h);

  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null));

  test('the four methods map the native answers', () async {
    final calls = <MethodCall>[];
    handle((call) async {
      calls.add(call);
      return switch (call.method) {
        'versionCode' => 7,
        'canInstall' => true,
        'openInstallSettings' => true,
        'install' => {'ok': true, 'error': null},
        _ => null,
      };
    });
    final p = port();
    expect(await p.versionCode(), 7);
    expect(await p.canInstall(), isTrue);
    expect(await p.openInstallSettings(), isTrue);
    final start = await p.install('/cache/12.apk');
    expect(start.ok, isTrue);
    expect(calls.last.arguments, {'path': '/cache/12.apk'});
  });

  test('channel errors never throw', () async {
    handle((call) async => throw PlatformException(code: 'boom'));
    final p = port();
    expect(await p.versionCode(), -1);
    expect(await p.canInstall(), isFalse);
    expect(await p.openInstallSettings(), isFalse);
    final start = await p.install('/x.apk');
    expect(start.ok, isFalse);
  });

  test('a missing plugin and an unsupported platform never throw', () async {
    // No handler registered: MissingPluginException inside.
    final p = port();
    expect(await p.versionCode(), -1);
    expect(await p.canInstall(), isFalse);
    expect((await p.install('/x.apk')).ok, isFalse);
    final off = ChannelAppUpdatePort(channel: channel, supported: false);
    expect(await off.versionCode(), -1);
    expect(await off.canInstall(), isFalse);
    expect(await off.openInstallSettings(), isFalse);
    expect((await off.install('/x.apk')).error, 'not Android');
  });

  test('a malformed install answer is a failure', () async {
    handle((call) async => 'nonsense');
    expect((await port().install('/x.apk')).ok, isFalse);
  });

  test('installStatus calls from native arrive on the stream', () async {
    final p = port();
    final seen = <InstallStatus>[];
    final sub = p.statuses.listen(seen.add);
    Future<void> push(Object? args) async {
      final data = const StandardMethodCodec()
          .encodeMethodCall(MethodCall('installStatus', args));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, data, (_) {});
    }

    await push({'status': -1, 'message': null, 'pending': true});
    await push({'status': 3, 'message': 'aborted'});
    await push('garbage');
    await Future<void>.delayed(Duration.zero);
    expect(seen.length, 2);
    expect(seen[0].pending, isTrue);
    expect(seen[1].aborted, isTrue);
    await sub.cancel();
  });
}
