import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_mobile/services/bike_live.dart';

/// Fake BLE: a connection stream and a frame stream; time is the test clock.
class _Fakes {
  final conn = StreamController<bool>.broadcast(sync: true);
  final frames = StreamController<Object?>.broadcast(sync: true);
  late final BikeLiveService live;

  _Fakes({bool connected = false}) {
    live = BikeLiveService()
      ..attach(
          connection: conn.stream,
          frames: frames.stream,
          initiallyConnected: connected);
  }

  void frame() => frames.add(Object());

  void dispose() {
    live.dispose();
    conn.close();
    frames.close();
  }
}

void main() {
  test('defaults are the provisional D-148 values', () {
    expect(kBikeLiveFreshWindow, const Duration(seconds: 3));
    expect(kRideSessionGrace, const Duration(seconds: 60));
  });

  testWidgets('not live without a link even when frames arrive',
      (tester) async {
    final f = _Fakes();
    f.frame();
    f.frame();
    expect(f.live.bikeLive, isFalse);
    f.dispose();
  });

  testWidgets('live after the link is up and two fresh frames arrived',
      (tester) async {
    final f = _Fakes();
    final seen = <bool>[];
    f.live.addListener(() => seen.add(f.live.value));
    f.conn.add(true);
    expect(f.live.bikeLive, isFalse, reason: 'link alone is not enough');
    f.frame();
    expect(f.live.bikeLive, isFalse, reason: 'hysteresis: one frame');
    await tester.pump(const Duration(milliseconds: 100));
    f.frame();
    expect(f.live.bikeLive, isTrue);
    expect(seen, [true]);
    f.dispose();
  });

  testWidgets('goes not live after a full window without frames',
      (tester) async {
    final f = _Fakes(connected: true);
    f.frame();
    f.frame();
    expect(f.live.bikeLive, isTrue);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(f.live.bikeLive, isTrue, reason: 'still inside the window');
    await tester.pump(const Duration(milliseconds: 200));
    expect(f.live.bikeLive, isFalse);
    f.dispose();
  });

  testWidgets('a steady frame stream keeps it live past the window',
      (tester) async {
    final f = _Fakes(connected: true);
    f.frame();
    f.frame();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
      f.frame();
    }
    expect(f.live.bikeLive, isTrue);
    f.dispose();
  });

  testWidgets('a link drop ends live at once', (tester) async {
    final f = _Fakes(connected: true);
    f.frame();
    f.frame();
    f.conn.add(false);
    expect(f.live.bikeLive, isFalse);
    f.frame();
    expect(f.live.bikeLive, isFalse,
        reason: 'frames without a link do not count');
    f.dispose();
  });

  testWidgets('frames spread wider than the window do not add up',
      (tester) async {
    final f = _Fakes(connected: true);
    f.frame();
    await tester.pump(const Duration(seconds: 4));
    f.frame();
    expect(f.live.bikeLive, isFalse);
    f.frame();
    expect(f.live.bikeLive, isTrue);
    f.dispose();
  });

  testWidgets('re-entering live after a dropout needs fresh frames',
      (tester) async {
    final f = _Fakes(connected: true);
    f.frame();
    f.frame();
    await tester.pump(const Duration(seconds: 4));
    expect(f.live.bikeLive, isFalse);
    f.frame();
    expect(f.live.bikeLive, isFalse);
    f.frame();
    expect(f.live.bikeLive, isTrue);
    f.dispose();
  });
}
