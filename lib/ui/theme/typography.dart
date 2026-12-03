import 'package:flutter/material.dart';

import 'package:vehicle_mobile/ui/theme/tokens.dart';

/// Font families bundled under `assets/fonts/` (SIL OFL, D-152 item 6).
abstract final class VehicleFonts {
  /// Archivo, variable `wdth` + `wght`: body text at normal width.
  static const String text = 'Archivo';

  /// Archivo again, condensed (`wdth` [numberWidth]) with tabular figures, for
  /// numbers and readouts.
  static const String numbers = 'Archivo';

  /// Chakra Petch (600, 700): screen and app-bar titles, the rail wordmark.
  static const String titles = 'ChakraPetch';

  /// Width axis value of the number face (condensed).
  static const double numberWidth = 70;
}

const List<FontFeature> _tabular = <FontFeature>[FontFeature.tabularFigures()];

/// A text-face style: [weight] drives both the font weight and the variable
/// `wght` axis of Archivo, at normal width.
TextStyle textFace(double size, FontWeight weight,
        {Color? color, double? height, double? letterSpacing}) =>
    TextStyle(
      fontFamily: VehicleFonts.text,
      fontSize: size,
      fontWeight: weight,
      fontVariations: [
        const FontVariation('wdth', 100),
        FontVariation('wght', weight.value.toDouble()),
      ],
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );

/// A number-face style: condensed Archivo with tabular figures so a changing
/// value does not jitter.
TextStyle numberFace(double size, FontWeight weight,
        {Color? color, double? height, double? letterSpacing}) =>
    TextStyle(
      fontFamily: VehicleFonts.numbers,
      fontSize: size,
      fontWeight: weight,
      fontVariations: [
        const FontVariation('wdth', VehicleFonts.numberWidth),
        FontVariation('wght', weight.value.toDouble()),
      ],
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: _tabular,
    );

/// A title style in Chakra Petch (only 600 and 700 are bundled).
TextStyle titleFace(double size, FontWeight weight,
        {Color? color, double? height, double? letterSpacing}) =>
    TextStyle(
      fontFamily: VehicleFonts.titles,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );

/// The text theme of the app: Archivo for text, condensed Archivo for the
/// display styles (the numerals), Chakra Petch for headlines and titles.
TextTheme buildTextTheme(VehicleTokens t) {
  return TextTheme(
    // Hero numerals (speed).
    displayLarge: numberFace(104, FontWeight.w600,
        color: t.textPrimary, height: 1.0, letterSpacing: -1),
    // Large numerals (RPM, throttle).
    displayMedium: numberFace(56, FontWeight.w600,
        color: t.textPrimary, height: 1.05, letterSpacing: -0.5),
    // Tile numerals (coolant, battery).
    displaySmall:
        numberFace(36, FontWeight.w600, color: t.textPrimary, height: 1.1),
    headlineMedium: titleFace(26, FontWeight.w600, color: t.textPrimary),
    headlineSmall: titleFace(22, FontWeight.w600, color: t.textPrimary),
    titleLarge: titleFace(22, FontWeight.w600, color: t.textPrimary),
    titleMedium: textFace(17, FontWeight.w600, color: t.textPrimary),
    titleSmall: textFace(15, FontWeight.w600, color: t.textPrimary),
    bodyLarge: textFace(16, FontWeight.w400, color: t.textPrimary, height: 1.4),
    bodyMedium:
        textFace(14, FontWeight.w400, color: t.textPrimary, height: 1.4),
    bodySmall:
        textFace(12.5, FontWeight.w400, color: t.textSecondary, height: 1.35),
    labelLarge:
        textFace(15, FontWeight.w600, color: t.textPrimary, letterSpacing: 0.2),
    labelMedium: textFace(13, FontWeight.w500,
        color: t.textSecondary, letterSpacing: 0.3),
    // Upper-case, letter-spaced section captions.
    labelSmall: textFace(11.5, FontWeight.w600,
        color: t.textSecondary, letterSpacing: 1.3),
  );
}
