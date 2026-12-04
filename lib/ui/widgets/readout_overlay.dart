import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Large readout of a signal the rider asked for by voice while riding
/// (T93 item 6): name, value and unit over the Ride view, shown for a few
/// seconds by the shell.
class ReadoutOverlay extends StatelessWidget {
  const ReadoutOverlay({super.key, required this.readout});

  final SignalReadout readout;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final value = readout.live ? readout.valueText : context.l10n.readoutNoValue;
    return Semantics(
      container: true,
      liveRegion: true,
      label: '${readout.label}, $value ${readout.unitText}',
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey('readout-overlay'),
          padding: const EdgeInsets.symmetric(
              horizontal: Spacing.xl, vertical: Spacing.lg),
          decoration: ShapeDecoration(
            color: t.surfaceRaised,
            shape:
                vehicleShape(t, cut: 14, side: BorderSide(color: t.accent, width: 2)),
            shadows: neonGlow(t, t.accent, blur: 18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(readout.label.toUpperCase(),
                  style: titleFace(14, FontWeight.w600,
                      color: t.textSecondary, letterSpacing: 1.2)),
              const SizedBox(height: Spacing.sm),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value,
                    style: numberFace(96, FontWeight.w600, color: t.textPrimary)),
              ),
              if (readout.live)
                Text(readout.unitText,
                    style: textFace(20, FontWeight.w400, color: t.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}
