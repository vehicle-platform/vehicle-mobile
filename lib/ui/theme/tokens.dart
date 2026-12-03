import 'package:flutter/material.dart';

/// Colour tokens of the app (D-130 item 1). One place; screens read them
/// through `context.vehicle` and never hard-code a colour.
///
/// Colour carries meaning only: one blue [accent] for the active state, green
/// [linkUp] / red [linkDown] for the link (always with a text label), yellow
/// [advisory] (D-129 class P2) and red [critical] (class P1). The dark theme
/// is the cockpit theme (D-151: black glass, chamfered shapes, neon glow only
/// on live items); light and sunlight keep their plain surfaces.
@immutable
class VehicleTokens extends ThemeExtension<VehicleTokens> {
  const VehicleTokens({
    required this.background,
    required this.surface,
    required this.surfaceRaised,
    required this.outline,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.onAccent,
    required this.live,
    required this.linkUp,
    required this.linkDown,
    required this.accentDim,
    required this.stale,
    required this.noData,
    required this.notPolled,
    required this.error,
    required this.record,
  });

  /// Screen background.
  final Color background;

  /// Panel / row surface.
  final Color surface;

  /// Raised surface (inputs, chips, selected rows).
  final Color surfaceRaised;

  /// Hairline dividers and borders.
  final Color outline;
  final Color textPrimary;
  final Color textSecondary;

  /// The single accent colour: live/active state, selection, primary actions.
  final Color accent;
  final Color onAccent;

  /// Signal / link states.
  final Color live;

  /// Link indicator: connected / live (green in the dark theme).
  final Color linkUp;

  /// Link indicator: not connected (red in the dark theme).
  final Color linkDown;

  /// Off segments of the rev bar and unfilled progress ticks.
  final Color accentDim;
  final Color stale;
  final Color noData;
  final Color notPolled;
  final Color error;

  /// Recording indicator / record action.
  final Color record;

  /// True for the cockpit dark theme (chamfer shapes and glow apply there).
  bool get isCockpit => background == dark.background;

  /// Advisory (D-129 P2): yellow in the dark theme, amber in the others.
  Color get advisory => stale;

  /// Critical (D-129 P1): red.
  Color get critical => error;

  /// Hairline divider colour.
  Color get hairline => outline;

  /// Warning tone for caution banners (same hue as [advisory]).
  Color get warning => stale;

  /// Cockpit dark (default, D-151): open black glass, bright ink, neon blue
  /// for the active state, green/red for the link, yellow P2, red P1.
  static const VehicleTokens dark = VehicleTokens(
    background: Color(0xFF04060A),
    surface: Color(0xFF0A0F17),
    surfaceRaised: Color(0xFF101824),
    outline: Color(0xFF1C2A3C),
    textPrimary: Color(0xFFFAFCFF),
    textSecondary: Color(0xFFB8C6D8),
    accent: Color(0xFF4FCDFF),
    onAccent: Color(0xFF00131F),
    live: Color(0xFF4FCDFF),
    linkUp: Color(0xFF3DFF9A),
    linkDown: Color(0xFFFF5470),
    accentDim: Color(0xFF0F2A3D),
    stale: Color(0xFFFFE04A),
    noData: Color(0xFF8592A3),
    notPolled: Color(0xFF8F9BB0),
    error: Color(0xFFFF5470),
    record: Color(0xFFFF5470),
  );

  /// Warm off-white (follows the system setting); every text and state colour
  /// keeps WCAG AA contrast on the light surfaces (checked by a test).
  static const VehicleTokens light = VehicleTokens(
    background: Color(0xFFF3F2EF),
    surface: Color(0xFFFAF9F7),
    surfaceRaised: Color(0xFFE9E8E4),
    outline: Color(0xFFD3D1CB),
    textPrimary: Color(0xFF16181B),
    textSecondary: Color(0xFF53585E),
    accent: Color(0xFF096A61),
    onAccent: Color(0xFFFFFFFF),
    live: Color(0xFF096A61),
    linkUp: Color(0xFF0B6B3A),
    linkDown: Color(0xFFB3261E),
    accentDim: Color(0xFFD3D1CB),
    stale: Color(0xFF8A5700),
    noData: Color(0xFF5B6168),
    notPolled: Color(0xFF50607A),
    error: Color(0xFFB3261E),
    record: Color(0xFFB3261E),
  );

  /// Sunlight (direct daylight on a phone): white surfaces, black text and
  /// darker state colours so every text and state colour reaches WCAG AAA
  /// (7:1) on every surface, and borders strong enough to survive glare
  /// (checked by a test). The theme also draws borders 2 px wide.
  static const VehicleTokens sunlight = VehicleTokens(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF5F6F7),
    surfaceRaised: Color(0xFFE2E5E9),
    outline: Color(0xFF4A525B),
    textPrimary: Color(0xFF000000),
    textSecondary: Color(0xFF262B31),
    accent: Color(0xFF00504A),
    onAccent: Color(0xFFFFFFFF),
    live: Color(0xFF00504A),
    linkUp: Color(0xFF00501F),
    linkDown: Color(0xFF8A1A14),
    accentDim: Color(0xFFB6BCC4),
    stale: Color(0xFF633D00),
    noData: Color(0xFF363C43),
    notPolled: Color(0xFF2F3C55),
    error: Color(0xFF8A1A14),
    record: Color(0xFF8A1A14),
  );

  @override
  VehicleTokens copyWith({
    Color? background,
    Color? surface,
    Color? surfaceRaised,
    Color? outline,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? onAccent,
    Color? live,
    Color? linkUp,
    Color? linkDown,
    Color? accentDim,
    Color? stale,
    Color? noData,
    Color? notPolled,
    Color? error,
    Color? record,
  }) {
    return VehicleTokens(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      outline: outline ?? this.outline,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      live: live ?? this.live,
      linkUp: linkUp ?? this.linkUp,
      linkDown: linkDown ?? this.linkDown,
      accentDim: accentDim ?? this.accentDim,
      stale: stale ?? this.stale,
      noData: noData ?? this.noData,
      notPolled: notPolled ?? this.notPolled,
      error: error ?? this.error,
      record: record ?? this.record,
    );
  }

  @override
  VehicleTokens lerp(ThemeExtension<VehicleTokens>? other, double t) {
    if (other is! VehicleTokens) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return VehicleTokens(
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      surfaceRaised: mix(surfaceRaised, other.surfaceRaised),
      outline: mix(outline, other.outline),
      textPrimary: mix(textPrimary, other.textPrimary),
      textSecondary: mix(textSecondary, other.textSecondary),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      live: mix(live, other.live),
      linkUp: mix(linkUp, other.linkUp),
      linkDown: mix(linkDown, other.linkDown),
      accentDim: mix(accentDim, other.accentDim),
      stale: mix(stale, other.stale),
      noData: mix(noData, other.noData),
      notPolled: mix(notPolled, other.notPolled),
      error: mix(error, other.error),
      record: mix(record, other.record),
    );
  }
}

/// `context.vehicle` -> the active [VehicleTokens].
extension VehicleThemeContext on BuildContext {
  VehicleTokens get vehicle =>
      Theme.of(this).extension<VehicleTokens>() ?? VehicleTokens.dark;
}
