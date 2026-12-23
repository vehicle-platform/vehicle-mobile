import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_mobile/services/line_file.dart';

void main() {
  late Directory tempDir;
  setUp(() => tempDir = Directory.systemTemp.createTempSync('line_file_test_'));
  tearDown(() => tempDir.deleteSync(recursive: true));

  test('a line written while a flush is running is kept, in order', () async {
    final file = File('${tempDir.path}/a.csv');
    final lines = LineFile(file)..writeln('0');
    final flushes = <Future<void>>[];
    for (var i = 1; i < 200; i++) {
      flushes.add(lines.flush()); // not awaited: an IOSink throws on the next line
      lines.writeln('$i');
      if (i % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    await Future.wait(flushes);
    await lines.close();
    expect(file.readAsLinesSync(), [for (var i = 0; i < 200; i++) '$i']);
  });

  test('close during a flush writes what is left', () async {
    final file = File('${tempDir.path}/a.csv');
    final lines = LineFile(file)..writeln('a');
    unawaited(lines.flush());
    lines.writeln('b');
    await lines.close();
    expect(file.readAsStringSync(), 'a\nb\n');
  });

  test('lines survive a failed flush and are written by the next one', () async {
    final file = File('${tempDir.path}/later/a.csv');
    final lines = LineFile(file)..writeln('a');
    await expectLater(lines.flush(), throwsA(isA<FileSystemException>()));
    file.parent.createSync();
    lines.writeln('b');
    await lines.close();
    expect(file.readAsStringSync(), 'a\nb\n');
  });
}
