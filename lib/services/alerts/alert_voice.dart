import 'dart:async';

import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/services/voice/critical_announcer.dart';

/// Speech policy of live alerts (PROVISIONAL amendment to D-129, T93).
/// P1 interrupts any speech and is spoken at once; P2 waits for the current
/// speech to end and is spoken once per alert instance (the announcer drops a
/// repeated key). The sentences come from the server rule text and the ARB.
class AlertVoice {
  AlertVoice({
    required this.announcer,
    required this.stopSpeaking,
    required this.whenIdle,
    this.onSpeechStart,
  });

  final CriticalAnnouncer announcer;

  /// Silences the current speech (and any listening-free speaking state).
  final Future<void> Function() stopSpeaking;

  /// Completes when the voice is neither listening nor speaking.
  final Future<void> Function() whenIdle;

  /// Debug latency probe: called right before the sentence is handed over.
  final void Function(LiveAlert alert)? onSpeechStart;

  Future<void> _tail = Future<void>.value();

  Future<void> call(LiveAlert alert) {
    final event = LiveAlertEvent(
        key: '${alert.id ?? alert.ts?.toIso8601String() ?? ''}|${alert.ruleId}',
        text: alert.text);
    if (alert.alertClass == LiveAlertClass.p1) {
      return _speak(alert, event, interrupt: true);
    }
    final next = _tail
        .catchError((Object _) {})
        .then((_) => _speak(alert, event, interrupt: false));
    _tail = next;
    return next;
  }

  Future<void> _speak(LiveAlert alert, LiveAlertEvent event,
      {required bool interrupt}) async {
    if (interrupt) {
      await stopSpeaking();
    } else {
      await whenIdle();
    }
    onSpeechStart?.call(alert);
    await announcer.announce(event);
  }
}
