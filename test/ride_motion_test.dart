import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/services/ride_motion.dart';

void main() {
  final t0 = DateTime(2026, 12, 4, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  test('becomes moving only after 3 s above 5 km/h', () {
    final m = RideMotion();
    m.onSpeed(6, at(0));
    m.onSpeed(6, at(2));
    expect(m.value, isFalse);
    m.onSpeed(6, at(3));
    expect(m.value, isTrue);
  });

  test('a dip below the threshold restarts the moving timer', () {
    final m = RideMotion();
    m.onSpeed(6, at(0));
    m.onSpeed(4, at(2));
    m.onSpeed(6, at(3));
    m.onSpeed(6, at(5));
    expect(m.value, isFalse);
    m.onSpeed(6, at(6));
    expect(m.value, isTrue);
  });

  test('becomes stopped only after 5 s below 2 km/h', () {
    final m = RideMotion();
    m.onSpeed(30, at(0));
    m.onSpeed(30, at(3));
    expect(m.value, isTrue);
    m.onSpeed(0, at(10));
    m.onSpeed(0, at(14));
    expect(m.value, isTrue);
    m.onSpeed(0, at(15));
    expect(m.value, isFalse);
  });

  test('a traffic light stop shorter than 5 s keeps moving', () {
    final m = RideMotion();
    m.onSpeed(30, at(0));
    m.onSpeed(30, at(3));
    m.onSpeed(0, at(4));
    m.onSpeed(0, at(8));
    m.onSpeed(25, at(9));
    m.onSpeed(0, at(10));
    m.onSpeed(0, at(14));
    expect(m.value, isTrue);
  });

  test('speeds between 2 and 5 km/h hold the current state', () {
    final m = RideMotion();
    m.onSpeed(30, at(0));
    m.onSpeed(30, at(3));
    m.onSpeed(3, at(4));
    m.onSpeed(3, at(20));
    expect(m.value, isTrue);
  });

  test('a missing speed counts as stopped and notifies once', () {
    final m = RideMotion();
    var n = 0;
    m.addListener(() => n++);
    m.onSpeed(30, at(0));
    m.onSpeed(30, at(3));
    m.onSpeed(null, at(4));
    m.onSpeed(null, at(9));
    expect(m.value, isFalse);
    expect(n, 2);
  });
}
