import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Link indicator (D-151): a diamond plus a text label, green when connected,
/// red when not. The label is always present so the state never relies on
/// colour alone. Glows in the cockpit theme only.
class LinkIndicator extends StatelessWidget {
  const LinkIndicator({super.key, required this.up, this.label});

  final bool up;

  /// Overrides the default "Live" / "Not connected" text.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final l = context.l10n;
    final color = up ? t.linkUp : t.linkDown;
    final text = label ?? (up ? l.linkUp : l.linkDown);
    return Semantics(
      container: true,
      label: text,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.rotate(
              angle: 0.7853981633974483,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                    color: color, boxShadow: neonGlow(t, color, blur: 9)),
              ),
            ),
            const SizedBox(width: Spacing.sm),
            Flexible(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium!.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                    shadows: neonTextGlow(t, color)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A list row with a 3 px status edge bar on the left (cockpit list rows):
/// no fill, no rounded box. [edge] null draws the hairline colour.
class EdgeRow extends StatelessWidget {
  const EdgeRow({super.key, required this.child, this.edge, this.glow = false});

  final Widget child;
  final Color? edge;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final color = edge ?? t.outline;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 3,
            decoration: BoxDecoration(
                color: color,
                boxShadow: glow ? neonGlow(t, color, blur: 6) : null),
          ),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// Thin progress tick under a readout: [fraction] 0..1 filled in [color] over
/// the dim track.
class ReadoutTick extends StatelessWidget {
  const ReadoutTick({super.key, required this.fraction, this.color});

  final double fraction;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    return ExcludeSemantics(
      child: SizedBox(
        height: 4,
        width: double.infinity,
        child: CustomPaint(
          painter: _TickPainter(
              fraction.clamp(0.0, 1.0), color ?? t.accent, t.accentDim),
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  _TickPainter(this.fraction, this.fill, this.track);

  final double fraction;
  final Color fill;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = track);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width * fraction, size.height),
        Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.fraction != fraction || old.fill != fill || old.track != track;
}

/// Number of segments of the [RevBar].
const int kRevSegments = 20;

/// Segmented rev bar (D-151): [kRevSegments] skewed segments, lit up to
/// [fraction]; [redZoneFrom] (0..1) paints the segments from there on in dim
/// red. The defs carry no redline, so callers pass null until they do.
class RevBar extends StatelessWidget {
  const RevBar({
    super.key,
    required this.fraction,
    this.redZoneFrom,
    this.scaleLabels = const <String>[],
    this.semanticLabel,
  });

  final double? fraction;
  final double? redZoneFrom;

  /// Evenly spaced labels under the bar (for example `0`, `3`, `6`).
  final List<String> scaleLabels;
  final String? semanticLabel;

  /// Lit segment count for [fraction].
  static int litSegments(double? fraction) =>
      ((fraction ?? 0).clamp(0.0, 1.0) * kRevSegments).round();

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 16,
              child: CustomPaint(
                painter: _RevPainter(
                  lit: litSegments(fraction),
                  redFrom: redZoneFrom == null
                      ? null
                      : (redZoneFrom! * kRevSegments).floor(),
                  on: t.accent,
                  off: t.accentDim,
                  red: Color.alphaBlend(
                      t.critical.withValues(alpha: 0.28), t.background),
                  glow: t.isCockpit,
                ),
              ),
            ),
            if (scaleLabels.isNotEmpty) ...[
              const SizedBox(height: Spacing.xs),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final s in scaleLabels)
                    Text(s,
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.2),
                        style: numberFace(12, FontWeight.w500,
                            color: t.textSecondary)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RevPainter extends CustomPainter {
  _RevPainter({
    required this.lit,
    required this.redFrom,
    required this.on,
    required this.off,
    required this.red,
    required this.glow,
  });

  final int lit;
  final int? redFrom;
  final Color on;
  final Color off;
  final Color red;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 2.0;
    final w = (size.width - gap * (kRevSegments - 1)) / kRevSegments;
    // Skew of about 18 degrees: the top edge leans right.
    final skew = size.height * 0.3249;
    for (var i = 0; i < kRevSegments; i++) {
      final x = i * (w + gap);
      final isOn = i < lit;
      final isRed = redFrom != null && i >= redFrom!;
      final color = isOn ? on : (isRed ? red : off);
      final path = Path()
        ..moveTo(x + skew, 0)
        ..lineTo(x + w, 0)
        ..lineTo(x + w - skew, size.height)
        ..lineTo(x, size.height)
        ..close();
      if (isOn && glow) {
        canvas.drawPath(
            path,
            Paint()
              ..color = color.withValues(alpha: 0.6)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      }
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_RevPainter old) =>
      old.lit != lit ||
      old.redFrom != redFrom ||
      old.on != on ||
      old.off != off ||
      old.red != red ||
      old.glow != glow;
}
