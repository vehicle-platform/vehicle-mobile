import 'dart:io';

/// A text file written line by line that accepts a line at any time.
///
/// `IOSink` does not: while its `flush()` is running, every write throws
/// ("StreamSink is bound to a stream") and the row is lost, and so does
/// `close()`. Here [writeln] only appends to memory, and [flush] hands
/// everything collected so far to the file, one flush after the other.
class LineFile {
  LineFile(this._file);

  final File _file;
  final StringBuffer _pending = StringBuffer();
  Future<void> _tail = Future<void>.value();
  RandomAccessFile? _handle;
  int _written = 0;

  void writeln(String line) => _pending.write('$line\n');

  /// Completes when every line written before the call is in the file. After a
  /// failure (a full disk) the lines are kept and the next flush tries again.
  Future<void> flush() => _locked(_drain);

  Future<void> close() => _locked(() async {
        try {
          await _drain();
        } finally {
          await _handle?.close();
          _handle = null;
        }
      });

  Future<void> _locked(Future<void> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _drain() async {
    if (_pending.isEmpty) return;
    final handle = _handle ??= await _file.open(mode: FileMode.write);
    final text = _pending.toString();
    _pending.clear();
    try {
      await handle.setPosition(_written); // over a write that failed halfway
      await handle.writeString(text);
      _written = await handle.position();
    } catch (_) {
      final newer = _pending.toString();
      _pending
        ..clear()
        ..write(text)
        ..write(newer);
      rethrow;
    }
  }
}
