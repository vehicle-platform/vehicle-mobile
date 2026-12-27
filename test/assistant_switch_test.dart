import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vehicle_mobile/services/bike_live.dart';
import 'package:vehicle_mobile/services/dispatch/assistant_switch.dart';

class FakePort implements AssistantSwitchPort {
  bool isAvailable = true;
  bool throwOnCall = false;
  AssistantSwitchResult switchResult =
      const AssistantSwitchResult(ok: true, changed: true);
  final calls = <String>[];

  @override
  Future<bool> available() async {
    calls.add('available');
    return isAvailable;
  }

  @override
  Future<AssistantSwitchResult> switchToUs() async {
    calls.add('switchToUs');
    if (throwOnCall) throw StateError('boom');
    return switchResult;
  }

  @override
  Future<AssistantSwitchResult> restore() async {
    calls.add('restore');
    if (throwOnCall) throw StateError('boom');
    return const AssistantSwitchResult(ok: true, changed: true);
  }

  @override
  Future<AssistantSwitchStatus> status() async => const AssistantSwitchStatus();

  List<String> get actions =>
      calls.where((c) => c != 'available').toList(growable: false);
}

class Flag extends ChangeNotifier implements ValueListenable<bool> {
  bool _v = false;
  @override
  bool get value => _v;
  set value(bool v) {
    if (_v == v) return;
    _v = v;
    notifyListeners();
  }
}

class FakeSession implements RideSessionPort {
  bool recording = false;
  @override
  bool get isRecording => recording;
  @override
  String? get sessionId => recording ? 'x' : null;
  @override
  Future<void> startAuto() async => recording = true;
  @override
  Future<void> stop() async => recording = false;
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePort port;
  late Flag active;
  late AssistantSwitchSettings settings;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    port = FakePort();
    active = Flag();
    settings = AssistantSwitchSettings();
  });

  AssistantSwitchPolicy policy() =>
      AssistantSwitchPolicy(rideActive: active, port: port, settings: settings);

  test('startup while not live restores once', () async {
    final p = policy();
    await p.start();
    expect(port.actions, ['restore']);
    p.dispose();
  });

  test('live switches once, ride end restores', () async {
    final p = policy();
    await p.start();
    port.calls.clear();
    active.value = true;
    await settle();
    await settle();
    expect(port.actions, ['switchToUs']);
    expect(p.switched, isTrue);
    // Another notification with the same state does not switch again.
    active.value = false;
    await settle();
    await settle();
    expect(port.actions, ['switchToUs', 'restore']);
    expect(p.switched, isFalse);
    p.dispose();
  });

  test('setting off: no calls, and a live edge does nothing', () async {
    SharedPreferences.setMockInitialValues(
        {AssistantSwitchSettings.key: false});
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    active.value = false;
    await settle();
    expect(port.calls, isEmpty);
    p.dispose();
  });

  test('turning the setting off during a ride restores', () async {
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    await settle();
    port.calls.clear();
    await settings.setEnabled(false);
    await settle();
    await settle();
    expect(port.actions, ['restore']);
    p.dispose();
  });

  test('turning the setting on during a ride switches', () async {
    SharedPreferences.setMockInitialValues(
        {AssistantSwitchSettings.key: false});
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    expect(port.calls, isEmpty);
    await settings.setEnabled(true);
    await settle();
    await settle();
    expect(port.actions, ['switchToUs']);
    p.dispose();
  });

  test('permission missing: no switch or restore calls', () async {
    port.isAvailable = false;
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    active.value = false;
    await settle();
    expect(port.actions, isEmpty);
    p.dispose();
  });

  test('failed switch keeps the error and tries again on the next edge',
      () async {
    port.switchResult =
        const AssistantSwitchResult(ok: false, error: 'SecurityException');
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    await settle();
    expect(settings.lastError, 'SecurityException');
    expect(p.switched, isFalse);
    port.switchResult = const AssistantSwitchResult(ok: true, changed: true);
    active.value = false;
    await settle();
    active.value = true;
    await settle();
    await settle();
    expect(settings.lastError, isNull);
    expect(p.switched, isTrue);
    p.dispose();
  });

  test('a port that throws never throws out of the policy', () async {
    port.throwOnCall = true;
    final p = policy();
    await p.start();
    active.value = true;
    await settle();
    await settle();
    expect(settings.lastError, isNotNull);
    p.dispose();
  });

  test('follows AutoRideSession: restore only after the grace', () async {
    const grace = Duration(milliseconds: 200);
    Future<void> wait(Duration d) => Future<void>.delayed(d);
    final live = Flag();
    final auto =
        AutoRideSession(bikeLive: live, session: FakeSession(), grace: grace);
    final p = AssistantSwitchPolicy(
        rideActive: auto.rideActive, port: port, settings: settings);
    await p.start();
    port.calls.clear();

    live.value = true;
    await wait(const Duration(milliseconds: 20));
    expect(port.actions, ['switchToUs']);

    live.value = false;
    await wait(const Duration(milliseconds: 100));
    expect(port.actions, ['switchToUs'], reason: 'inside the grace');
    live.value = true; // data came back: no second switch
    await wait(const Duration(milliseconds: 20));
    expect(port.actions, ['switchToUs']);

    live.value = false;
    await wait(const Duration(milliseconds: 320));
    expect(port.actions, ['switchToUs', 'restore']);
    p.dispose();
    auto.dispose();
  });

  group('ChannelAssistantSwitchPort', () {
    const channel = MethodChannel('test/dispatch_switch');
    final log = <String>[];

    setUp(() {
      log.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        log.add(call.method);
        switch (call.method) {
          case 'available':
            return true;
          case 'switchToUs':
            return {'ok': true, 'changed': true, 'error': null};
          case 'restore':
            return {'ok': false, 'changed': false, 'error': 'nope'};
          case 'status':
            return {
              'available': true,
              'current': 'a/b',
              'stored': 'c/d',
              'ours': false,
              'package': 'dev.kanthaka.app',
            };
        }
        throw PlatformException(code: 'x');
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('maps the native answers', () async {
      final port =
          ChannelAssistantSwitchPort(channel: channel, supported: true);
      expect(await port.available(), isTrue);
      expect((await port.switchToUs()).changed, isTrue);
      final r = await port.restore();
      expect(r.ok, isFalse);
      expect(r.error, 'nope');
      final s = await port.status();
      expect(s.available, isTrue);
      expect(s.stored, 'c/d');
      expect(s.packageName, 'dev.kanthaka.app');
    });

    test('channel errors and a missing plugin are results, not throws',
        () async {
      final missing = ChannelAssistantSwitchPort(
          channel: const MethodChannel('test/none'), supported: true);
      expect(await missing.available(), isFalse);
      expect((await missing.switchToUs()).ok, isFalse);
      expect((await missing.status()).available, isFalse);
    });

    test('unsupported platform makes no calls', () async {
      final port =
          ChannelAssistantSwitchPort(channel: channel, supported: false);
      expect(await port.available(), isFalse);
      expect((await port.restore()).ok, isFalse);
      expect(log, isEmpty);
    });
  });
}
