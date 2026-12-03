import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One observed entry of the intercom button / headset key (T1 of the voice
/// document).
class ButtonLogEntry {
  const ButtonLogEntry(this.at, this.source, this.detail);

  final DateTime at;

  /// `intent`, `media_key`, `key_event`, `bluetooth`, `audio_route`, `info`.
  final String source;
  final String detail;

  String get line => '${at.toUtc().toIso8601String()}\t$source\t$detail';
}

/// In-memory log of the diagnostic page, exportable as tab-separated text.
class ButtonDiagnosticLog extends ChangeNotifier {
  final List<ButtonLogEntry> _entries = [];

  List<ButtonLogEntry> get entries => List.unmodifiable(_entries);

  void add(String source, String detail, {DateTime? at}) {
    _entries.add(ButtonLogEntry(at ?? DateTime.now(), source, detail));
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  /// Header plus one line per entry; the device name goes into the header so
  /// logs of several phones/intercoms stay apart.
  String export({String? header}) {
    final b = StringBuffer('# vehicle-mobile button diagnostic (T1/T2)\n');
    if (header != null && header.isNotEmpty) b.writeln('# $header');
    b.writeln('# time_utc\tsource\tdetail');
    for (final e in _entries) {
      b.writeln(e.line);
    }
    return b.toString();
  }
}

/// Bridge to the Android observers: Activity intents (VOICE_COMMAND, ASSIST),
/// a MediaSession for media-button events, Bluetooth headset broadcasts and
/// the audio route. Native events arrive as `event` calls and land in [log].
class ButtonDiagnostics {
  ButtonDiagnostics(
      {MethodChannel? channel, bool? supported, ButtonDiagnosticLog? log})
      : _channel = channel ?? const MethodChannel(channelName),
        _supported = supported ?? _isAndroid,
        log = log ?? ButtonDiagnosticLog();

  static const String channelName = 'vehicle_mobile/button_diag';

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel _channel;
  final bool _supported;
  final ButtonDiagnosticLog log;

  bool get supported => _supported;

  /// Starts the native observers and returns the first snapshot lines.
  Future<void> start() async {
    if (!_supported) {
      log.add('info', 'not available on this platform');
      return;
    }
    _channel.setMethodCallHandler(_onCall);
    try {
      await _channel.invokeMethod<void>('start');
      await snapshot();
    } on PlatformException catch (e) {
      log.add('info', 'start failed: ${e.message ?? e.code}');
    } on MissingPluginException {
      log.add('info', 'native observers missing');
    }
  }

  Future<void> stop() async {
    if (!_supported) return;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Nothing to release.
    } on MissingPluginException {
      // Not running inside the Android shell.
    }
  }

  /// Asks for the current audio route, SCO state and assistant settings.
  Future<void> snapshot() async {
    if (!_supported) return;
    try {
      final lines = await _channel.invokeListMethod<String>('snapshot');
      for (final l in lines ?? const <String>[]) {
        log.add('audio_route', l);
      }
    } on PlatformException catch (e) {
      log.add('info', 'snapshot failed: ${e.message ?? e.code}');
    } on MissingPluginException {
      // Not running inside the Android shell.
    }
  }

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method != 'event') return null;
    final args = call.arguments;
    if (args is Map) {
      final ts = args['tsMs'];
      log.add(
        '${args['source'] ?? 'info'}',
        '${args['detail'] ?? ''}',
        at: ts is int ? DateTime.fromMillisecondsSinceEpoch(ts) : null,
      );
    }
    return null;
  }
}
