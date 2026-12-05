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
    this.signalName = '',
    this.unit = '',
  });

  final String label;
  final String valueText;
  final String unitText;

  /// False when the signal has no fresh value ([valueText] is a placeholder).
  final bool live;

  /// Catalog name and raw catalog unit, so an active server alert about this
  /// signal can tint the readout.
  final String signalName;
  final String unit;
}

const _filler = {
  'show', 'me', 'the', 'my', 'what', 'whats', "what's", 'is', 'are', 'give',
  'display', 'check', 'of', 'current', 'tell', 'please', 'a', 'how', 'much',
  // Turkish fillers.
  'göster', 'goster', 'kaç', 'kac', 'kaçtır', 'ne', 'nedir', 'bana', 'şu',
  'an', 'şimdi', 'lütfen', 'söyle', 'oku', 'ver', 'mi', 'mı', 'mu', 'mü',
  'benim', 'şuan',
};

/// Parses the `readoutAliases` translation string (`NAME=a|b c;NAME2=d`) into
/// catalog signal name -> spoken aliases. Names not in the catalog are dropped
/// by the resolver, so a translation can never add a signal.
Map<String, List<String>> parseReadoutAliases(String raw) {
  final out = <String, List<String>>{};
  for (final entry in raw.split(';')) {
    final eq = entry.indexOf('=');
    if (eq <= 0) continue;
    final list = entry
        .substring(eq + 1)
        .split('|')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    if (list.isNotEmpty) out[entry.substring(0, eq).trim()] = list;
  }
  return out;
}

List<String> _words(String text) => text
    .replaceAll('İ', 'i')
    .replaceAll('I', 'ı')
    .toLowerCase()
    .split(RegExp(r"[^a-z0-9'çğıöşüâî]+"))
    .where((w) => w.isNotEmpty)
    .toList();

/// A phrase word matches a keyword when one starts with the other (3+ letters
/// for the reverse direction), so Turkish suffixes ("voltajı") and English
/// variants ("temperature" for TEMP) both work.
bool _wordMatches(String phraseWord, String keyword) =>
    keyword.startsWith(phraseWord) ||
    (keyword.length >= 3 && phraseWord.startsWith(keyword));

/// Closed vocabulary (D-145): a phrase matches a catalog signal only through
/// that signal's catalog label, its catalog name, or an [aliases] entry for it
/// (the active language's translation, keyed by catalog name). Several
/// matches pick live signals first, then the shortest label. When an alias
/// matched, its first entry is the spoken label. Null when nothing matches.
SignalReadout? resolveSignalReadout(SignalSnapshot snapshot, String phrase,
    {Map<String, List<String>> aliases = const {}}) {
  final words = _words(phrase).where((w) => !_filler.contains(w)).toList();
  if (words.isEmpty) return null;
  SignalView? best;
  String? bestAlias;
  for (final s in snapshot.signals) {
    String? alias;
    var ok = false;
    final own = [..._words(s.label), ..._words(s.signal.name)];
    if (words.every((w) => own.any((k) => _wordMatches(w, k)))) ok = true;
    if (!ok) {
      for (final a in aliases[s.signal.name] ?? const <String>[]) {
        final aw = _words(a);
        // Every alias word must be covered, and every phrase word used.
        if (aw.every((k) => words.any((w) => _wordMatches(w, k))) &&
            words.every((w) => aw.any((k) => _wordMatches(w, k)))) {
          ok = true;
          alias = aliases[s.signal.name]!.first;
          break;
        }
      }
    }
    if (!ok) continue;
    if (best == null ||
        (s.isLive && !best.isLive) ||
        (s.isLive == best.isLive && s.label.length < best.label.length)) {
      best = s;
      bestAlias = alias;
    }
  }
  if (best == null) return null;
  return SignalReadout(
    label: bestAlias == null
        ? best.label
        : bestAlias[0].toUpperCase() + bestAlias.substring(1),
    valueText: best.valueText,
    unitText: best.unitText,
    live: best.isLive,
    signalName: best.signal.name,
    unit: best.signal.unit,
  );
}
