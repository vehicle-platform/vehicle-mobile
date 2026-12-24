import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/models/session_meta.dart';

void main() {
  test('the session id holds the UTC start', () {
    expect(sessionStartUtc('20261220-090005-8394'),
        DateTime.utc(2026, 12, 20, 9, 0, 5));
    expect(sessionStartUtc('demo'), isNull);
    expect(sessionStartUtc('2026-12-20'), isNull);
  });
}
