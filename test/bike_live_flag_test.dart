import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_mobile/services/dispatch/bike_live_flag.dart';

class _Flag extends ChangeNotifier implements ValueListenable<bool> {
  bool _v = false;
  @override
  bool get value => _v;
  set value(bool v) {
    _v = v;
    notifyListeners();
  }
}

class _Sink implements BikeLiveFlagSink {
  final List<int> published = [];
  @override
  Future<void> publish(int untilEpochMs) async => published.add(untilEpochMs);
}

void main() {
  testWidgets('publishes an expiry while live, refreshes it, clears it',
      (tester) async {
    final flag = _Flag();
    final sink = _Sink();
    var now = 1000000;
    final writer =
        BikeLiveFlagWriter(bikeLive: flag, sink: sink, nowMs: () => now);
    expect(sink.published, [0], reason: 'starts not live');

    flag.value = true;
    expect(sink.published.last, 1000000 + kBikeLiveFlagTtl.inMilliseconds);

    now += 1000;
    await tester.pump(kBikeLiveFlagHeartbeat);
    expect(sink.published.last, 1001000 + kBikeLiveFlagTtl.inMilliseconds);
    final beats = sink.published.length;

    flag.value = false;
    expect(sink.published.last, 0);
    await tester.pump(const Duration(seconds: 10));
    expect(sink.published.length, beats + 1,
        reason: 'no heartbeat while not live');
    writer.dispose();
  });

  test('the channel sink sends the expiry to the native side', () async {
    const channel = MethodChannel('test/dispatch');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final sink = ChannelBikeLiveFlagSink(channel: channel, supported: true);
    await sink.publish(42);
    expect(calls.single.method, 'setBikeLive');
    expect(calls.single.arguments, {'untilMs': 42});
  });

  test('the channel sink is silent where there is no native side', () async {
    const channel = MethodChannel('test/dispatch_missing');
    await ChannelBikeLiveFlagSink(channel: channel, supported: true).publish(1);
    await ChannelBikeLiveFlagSink(channel: channel, supported: false)
        .publish(1);
  });
}
