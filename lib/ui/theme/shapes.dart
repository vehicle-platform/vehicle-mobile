import 'package:flutter/material.dart';

import 'package:vehicle_mobile/ui/theme/tokens.dart';

/// Shape language of the cockpit dark theme (D-151): corners are cut at 45
/// degrees instead of rounded, structure comes from hairlines and a thin edge
/// bar, and neon glow marks only live items (link, active nav item, primary
/// button, alert value). Light and sunlight keep small rounded corners.
abstract final class Chamfer {
  /// Cut length of a chamfered corner, in logical pixels.
  static const double cut = 10;

  /// Smaller cut for chips and swatches.
  static const double cutSmall = 6;

  /// Corner radii of the chamfer (top-left and bottom-right are cut).
  static const BorderRadius corners = BorderRadius.only(
      topLeft: Radius.circular(cut), bottomRight: Radius.circular(cut));
}

/// The border of buttons, chips and banners: chamfered in the cockpit theme,
/// slightly rounded elsewhere. [side] draws an optional outline.
OutlinedBorder vehicleShape(VehicleTokens t,
    {double cut = Chamfer.cut, BorderSide side = BorderSide.none}) {
  if (t.isCockpit) {
    return BeveledRectangleBorder(
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(cut),
        bottomRight: Radius.circular(cut),
      ),
      side: side,
    );
  }
  return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4), side: side);
}

/// Soft neon shadow in the hue of [color]; empty outside the cockpit theme.
List<BoxShadow> neonGlow(VehicleTokens t, Color color,
    {double blur = 12, double alpha = 0.55}) {
  if (!t.isCockpit) return const <BoxShadow>[];
  return [
    BoxShadow(
        color: color.withValues(alpha: alpha),
        blurRadius: blur,
        spreadRadius: -2)
  ];
}

/// Glow for text, same rule as [neonGlow].
List<Shadow> neonTextGlow(VehicleTokens t, Color color,
    {double blur = 12, double alpha = 0.6}) {
  if (!t.isCockpit) return const <Shadow>[];
  return [Shadow(color: color.withValues(alpha: alpha), blurRadius: blur)];
}
