import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// CSV files of a session, in the order they are repaired.
const List<String> _csvNames = ['telemetry.csv', 'events.csv', 'imu.csv', 'gps.csv', 'signals.csv'];
const Set<String> _optionalCsvNames = {'imu.csv', 'gps.csv', 'signals.csv'};

/// Completes a session whose recording never reached `stop()` (the app was
/// killed or the phone switched off), so vehicle-server accepts it: without
/// `summary.json`, or with half a row at the end of a CSV file, it refuses the
/// whole ride. Does nothing when `summary.json` is readable.
///
/// A row without its line end is dropped, and an optional CSV without even a
/// header is deleted (it holds no data). `summary.json` gets only the figures
/// telemetry.csv and events.csv give, plus `interrupted: true`.
///
/// Must not be called for the session being recorded.
Future<void> recoverInterruptedSession(Directory dir) async {
  if (!await dir.exists() || await _hasSummary(dir)) return;

  for (final name in _csvNames) {
    final file = File('${dir.path}/$name');
    if (!await file.exists()) continue;
    final length = await _trimToLastLine(file);
    if (length == 0 && _optionalCsvNames.contains(name)) await file.delete();
  }

  final telemetry = await _scan(File('${dir.path}/telemetry.csv'));
  final events = await _scan(File('${dir.path}/events.csv'));
  final expected = telemetry.rows + telemetry.lost;
  final summary = <String, dynamic>{
    'interrupted': true,
    'duration_ms': math.max(telemetry.lastMonoMs, events.lastMonoMs),
    'packet_count': telemetry.rows,
    'lost_count': telemetry.lost,
    'loss_percent': expected == 0 ? 0.0 : telemetry.lost / expected * 100,
    'first_packet_utc': telemetry.firstUtc,
    'last_packet_utc': telemetry.lastUtc,
  };
  // Renamed into place, so an app killed here leaves no half summary behind.
  final partial = File('${dir.path}/summary.json.tmp');
  await partial.writeAsString(const JsonEncoder.withIndent('  ').convert(summary), flush: true);
  await partial.rename('${dir.path}/summary.json');
}

Future<bool> _hasSummary(Directory dir) async {
  final file = File('${dir.path}/summary.json');
  if (!await file.exists()) return false;
  try {
    return jsonDecode(await file.readAsString()) is Map<String, dynamic>;
  } on FormatException {
    return false; // written halfway
  } on FileSystemException {
    return false; // not UTF-8
  }
}

/// Cuts everything after the last line end; returns the new length.
Future<int> _trimToLastLine(File file) async {
  const chunk = 64 * 1024;
  final handle = await file.open(mode: FileMode.append);
  try {
    final length = await handle.length();
    var end = length;
    while (end > 0) {
      final start = math.max(0, end - chunk);
      await handle.setPosition(start);
      final newline = (await handle.read(end - start)).lastIndexOf(0x0A);
      if (newline >= 0) {
        end = start + newline + 1;
        break;
      }
      end = start;
    }
    if (end < length) await handle.truncate(end);
    return end;
  } finally {
    await handle.close();
  }
}

class _CsvScan {
  int rows = 0;
  int lost = 0;
  int lastMonoMs = 0;
  String? firstUtc;
  String? lastUtc;
}

/// Reads the leading columns every session CSV shares (`rx_utc_iso`,
/// `rx_mono_ms`) and telemetry.csv's `lost_since_prev`. None of them is quoted.
Future<_CsvScan> _scan(File file) async {
  final result = _CsvScan();
  if (!await file.exists()) return result;
  final lines =
      file.openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter());
  var lostColumn = -1;
  var header = true;
  await for (final line in lines) {
    final cells = line.split(',');
    if (header) {
      header = false;
      lostColumn = cells.indexOf('lost_since_prev');
      continue;
    }
    if (cells.length < 2) continue;
    result.rows++;
    result.firstUtc ??= cells[0];
    result.lastUtc = cells[0];
    result.lastMonoMs = int.tryParse(cells[1]) ?? result.lastMonoMs;
    if (lostColumn >= 0 && lostColumn < cells.length) result.lost += int.tryParse(cells[lostColumn]) ?? 0;
  }
  return result;
}
