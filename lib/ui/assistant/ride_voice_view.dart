import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/ui/rides/quantities.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// First sentence of an answer: the one short line of the riding voice mode.
/// The text is the server's own; nothing is rephrased or shortened inside a
/// sentence.
String firstSentence(String text) {
  final trimmed = text.trim();
  final m = RegExp(r'^.*?[.!?](?=\s|$)', dotAll: true).firstMatch(trimmed);
  return (m?.group(0) ?? trimmed).trim();
}

/// Riding voice mode of the assistant (D-151): nothing to touch. The last
/// question, the answer's key value huge, one short sentence and a note that
/// answers are also read out on the intercom. The rider talks with the
/// intercom button; [listening] (the intercom push-to-talk is held) shows the
/// glowing [ListeningIndicator].
class RideVoiceView extends StatelessWidget {
  const RideVoiceView({
    super.key,
    required this.lastQuestion,
    required this.hero,
    required this.sentence,
    required this.listening,
  });

  final String? lastQuestion;

  /// The key value of the last answer, null when it had none.
  final ChatDatum? hero;
  final String? sentence;
  final bool listening;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final l = context.l10n;
    final theme = Theme.of(context);
    final empty = sentence == null && hero == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Spacing.lg, Spacing.lg, Spacing.lg, Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (lastQuestion != null)
                    Text('“$lastQuestion”',
                        style: theme.textTheme.bodyMedium!
                            .copyWith(color: t.textSecondary)),
                  if (empty)
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.xl),
                      child: Text(l.assistantRideEmpty,
                          style: theme.textTheme.headlineSmall),
                    ),
                  if (hero != null) ...[
                    const SizedBox(height: Spacing.md),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(hero!.value,
                                key: const ValueKey('ride-hero-value'),
                                style: numberFace(96, FontWeight.w700,
                                    color: t.textPrimary, height: 0.95)),
                          ),
                        ),
                        if (hero!.unit != null) ...[
                          const SizedBox(width: Spacing.sm),
                          Text(hero!.unit!,
                              style: numberFace(28, FontWeight.w500,
                                  color: t.textSecondary)),
                        ],
                      ],
                    ),
                    Text(hero!.label, style: theme.textTheme.bodyMedium),
                  ],
                  if (sentence != null) ...[
                    const SizedBox(height: Spacing.md),
                    Text(sentence!,
                        key: const ValueKey('ride-sentence'),
                        style: textFace(24, FontWeight.w600,
                            color: t.textPrimary, height: 1.2)),
                  ],
                ],
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: Spacing.sm),
            decoration: BoxDecoration(
                border: Border(top: BorderSide(color: t.hairline))),
            child: Text(l.assistantRideNote,
                key: const ValueKey('ride-note'),
                style: theme.textTheme.bodySmall!.copyWith(color: t.noData)),
          ),
          SizedBox(
            height: 130,
            child: Center(
              child: listening
                  ? const ListeningIndicator()
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Glowing chamfered microphone with a level wave and the word "Listening".
/// Shown only while the push-to-talk (intercom button) is held. The wave is
/// decorative: the voice plugin exposes no input level here (static when the
/// system asks for reduced motion).
class ListeningIndicator extends StatefulWidget {
  const ListeningIndicator({super.key, this.speaking = false});

  /// The answer is being spoken (distinct from capturing speech).
  final bool speaking;

  @override
  State<ListeningIndicator> createState() => _ListeningIndicatorState();
}

class _ListeningIndicatorState extends State<ListeningIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _wave.stop();
      _wave.value = 0.5;
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final label = widget.speaking
        ? context.l10n.assistantSpeaking
        : context.l10n.assistantListening;
    return Semantics(
      container: true,
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              key: ValueKey(
                  widget.speaking ? 'speaking-indicator' : 'listening-indicator'),
              width: 64,
              height: 64,
              decoration: ShapeDecoration(
                shape: vehicleShape(t,
                    cut: 14, side: BorderSide(color: t.accent, width: 2)),
                shadows: neonGlow(t, t.accent, blur: 18),
              ),
              child: Icon(widget.speaking ? Icons.volume_up : Icons.mic,
                  size: 30, color: t.accent),
            ),
            const SizedBox(height: Spacing.sm),
            SizedBox(
              height: 18,
              width: 60,
              child: AnimatedBuilder(
                animation: _wave,
                builder: (_, __) =>
                    CustomPaint(painter: _WavePainter(_wave.value, t.accent)),
              ),
            ),
            Text(label,
                style: Theme.of(context).textTheme.labelLarge!.copyWith(
                    color: t.accent, shadows: neonTextGlow(t, t.accent))),
          ],
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.phase, this.color);

  final double phase;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 9;
    final paint = Paint()..color = color;
    final step = size.width / bars;
    for (var i = 0; i < bars; i++) {
      final h = size.height *
          (0.25 + 0.75 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi + i * 0.9)));
      final x = i * step + step / 2;
      canvas.drawRect(
          Rect.fromCenter(
              center: Offset(x, size.height / 2), width: 3, height: h),
          paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.phase != phase || old.color != color;
}

/// Right-hand panel of the wide layout: the readouts of the latest answer.
class DataPanel extends StatelessWidget {
  const DataPanel({super.key, required this.rows});

  /// Already built [InstrumentRow]s; empty shows a short hint.
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final l = context.l10n;
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(left: BorderSide(color: t.hairline))),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(upperFor(context, l.assistantDataPanelTitle),
                style: Theme.of(context).textTheme.labelSmall),
            const SizedBox(height: Spacing.md),
            if (rows.isEmpty)
              Text(l.assistantDataPanelEmpty,
                  style: Theme.of(context).textTheme.bodySmall)
            else
              Expanded(
                  child: SingleChildScrollView(child: Column(children: rows))),
          ],
        ),
      ),
    );
  }
}
