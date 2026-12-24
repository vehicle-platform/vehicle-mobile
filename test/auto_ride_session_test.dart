import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_mobile/services/bike_live.dart';

class FakeSession implements RideSessionPort {
  bool recording = false;
  String? id;
  Completer<void>? closing;
  int starts = 0;
  int stops = 0;
  bool failNextStart = false;

  @override
  bool get isRecording => recording;

  @override
  String? get sessionId => recording ? id : null;

  @override
  Future<void> startAuto() async {
    starts++;
    if (failNextStart) {
      failNextStart = false;
      throw StateError('disk full');
    }
    recording = true;
    id = 'auto-$starts';
  }

  @override
  Future<void> stop() async {
    stops++;
    await closing?.future;
    recording = false;
  }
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

void main() {
  group('AutoRideSession', () {
    testWidgets('starts when live and stops after the grace period',
        (tester) async {
      final flag = Flag();
      final session = FakeSession();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      expect(session.starts, 1);
      expect(session.recording, isTrue);

      flag.value = false;
      await tester.pump(const Duration(seconds: 59));
      expect(session.stops, 0, reason: 'inside the grace period');
      await tester.pump(const Duration(seconds: 2));
      expect(session.stops, 1);
      expect(session.recording, isFalse);
      auto.dispose();
    });

    testWidgets('live again inside the grace period keeps the same session',
        (tester) async {
      final flag = Flag();
      final session = FakeSession();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      flag.value = false;
      await tester.pump(const Duration(seconds: 30));
      flag.value = true;
      await tester.pump(const Duration(minutes: 5));
      expect(session.starts, 1);
      expect(session.stops, 0);
      auto.dispose();
    });

    testWidgets('a manual session is never started over or stopped',
        (tester) async {
      final flag = Flag();
      final session = FakeSession()..recording = true;
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      expect(session.starts, 0);
      flag.value = false;
      await tester.pump(const Duration(minutes: 5));
      expect(session.stops, 0);
      expect(session.recording, isTrue);
      auto.dispose();
    });

    testWidgets(
        'a session stopped by hand is not restarted until the next edge',
        (tester) async {
      final flag = Flag();
      final session = FakeSession();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      session.recording = false; // rider pressed Stop
      await tester.pump(const Duration(minutes: 2));
      expect(session.starts, 1);
      flag.value = false;
      await tester.pump(const Duration(minutes: 2));
      expect(session.stops, 0, reason: 'nothing left to stop');
      flag.value = true;
      await tester.pump();
      expect(session.starts, 2);
      auto.dispose();
    });

    testWidgets(
        'a manual session that replaced the automatic one is not stopped',
        (tester) async {
      final flag = Flag();
      final session = FakeSession();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      session.id = 'manual'; // rider pressed Stop, then Start with the form
      expect(auto.ownsSession, isFalse);
      flag.value = false;
      await tester.pump(const Duration(minutes: 2));
      expect(session.stops, 0);
      expect(session.recording, isTrue);
      auto.dispose();
    });

    testWidgets('live again while the old session is being closed starts one',
        (tester) async {
      final flag = Flag();
      final session = FakeSession()..closing = Completer<void>();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      flag.value = false;
      await tester.pump(const Duration(seconds: 61));
      expect(session.stops, 1);
      flag.value = true; // the files are still being written
      await tester.pump();
      session.closing!.complete();
      await tester.pump();
      expect(session.starts, 2);
      expect(session.recording, isTrue);
      auto.dispose();
    });

    testWidgets('a failed start is retried on the next live edge',
        (tester) async {
      final flag = Flag();
      final session = FakeSession()..failNextStart = true;
      final auto = AutoRideSession(bikeLive: flag, session: session);
      flag.value = true;
      await tester.pump();
      expect(session.recording, isFalse);
      expect(auto.ownsSession, isFalse);
      flag.value = false;
      await tester.pump(const Duration(minutes: 2));
      flag.value = true;
      await tester.pump();
      expect(session.recording, isTrue);
      auto.dispose();
    });

    testWidgets('already live at construction starts at once', (tester) async {
      final flag = Flag()..value = true;
      final session = FakeSession();
      final auto = AutoRideSession(bikeLive: flag, session: session);
      await tester.pump();
      expect(session.recording, isTrue);
      auto.dispose();
    });
  });
}
