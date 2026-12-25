import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/ui/shell/alert_scope.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// Large readout of a signal the rider asked for by voice while riding
/// (T93 item 6): name, value and unit over the Ride view, shown for a few
/// seconds by the shell. While a server alert about the same signal is on
/// screen the frame and value take the alert's class colour (P1 red, P2
/// yellow, T93 amendment); the app computes no threshold.
class ReadoutOverlay extends StatelessWidget {
  const ReadoutOverlay({super.key, required this.readout});

  final SignalReadout readout;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final value = readout.live ? readout.valueText : context.l10n.readoutNoValue;
    final alert = AlertScope.bannerOf(context);
    final hit = readout.live &&
        alert != null &&
        !alert.isClear &&
        alert.isAbout(readout.signalName, readout.unit);
    final edge = !hit
        ? t.accent
        : (alert.alertClass == LiveAlertClass.p1 ? t.critical : t.advisory);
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
                vehicleShape(t, cut: 14, side: BorderSide(color: edge, width: 2)),
            shadows: neonGlow(t, edge, blur: 18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(upperFor(context, readout.label),
                  style: titleFace(14, FontWeight.w600,
                      color: t.textSecondary, letterSpacing: 1.2)),
              const SizedBox(height: Spacing.sm),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value,
                    style: numberFace(96, FontWeight.w600,
                        color: hit ? edge : t.textPrimary)),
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
