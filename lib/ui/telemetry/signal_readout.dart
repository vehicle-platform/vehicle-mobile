import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';

/// One catalog signal asked for by voice, ready to show as a large readout on
/// the Ride view (T93 item 6). Labels, units and values come from the generated
/// catalog and the newest packet; nothing is computed here.
class SignalReadout {
  const SignalReadout({
    required this.label,
    required this.valueText,
    required this.unitText,
    required this.live,
  });

  final String label;
  final String valueText;
  final String unitText;

  /// False when the signal has no fresh value ([valueText] is a placeholder).
  final bool live;
}

const _filler = {
  'show', 'me', 'the', 'my', 'what', 'whats', "what's", 'is', 'are', 'give',
  'display', 'check', 'of', 'current', 'tell', 'please', 'a', 'how',
  'much', 'whatever',
};

/// Closed vocabulary (D-145): a phrase matches a catalog signal only when each
/// remaining word is the start of a word of the signal's label. Several
/// matches pick the shortest label, live ones first. Null when nothing matches.
SignalReadout? resolveSignalReadout(SignalSnapshot snapshot, String phrase) {
  final words = phrase
      .toLowerCase()
      .split(RegExp(r"[^a-z0-9']+"))
      .where((w) => w.isNotEmpty && !_filler.contains(w))
      .toList();
  if (words.isEmpty) return null;
  SignalView? best;
  for (final s in snapshot.signals) {
    final label = s.label.toLowerCase().split(RegExp(r'[^a-z0-9]+'));
    final ok = words.every((w) => label.any((l) => l.startsWith(w)));
    if (!ok) continue;
    if (best == null ||
        (s.isLive && !best.isLive) ||
        (s.isLive == best.isLive && s.label.length < best.label.length)) {
      best = s;
    }
  }
  if (best == null) return null;
  return SignalReadout(
    label: best.label,
    valueText: best.valueText,
    unitText: best.unitText,
    live: best.isLive,
  );
}
