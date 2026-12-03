// Generates the brand PNGs (app icons, favicon, web icons, logo) from the
// logo geometry in lib/ui/brand/kanthaka_logo.dart, which mirrors
// assets/brand/kanthaka-logo.svg (D-152). Not part of the normal test run:
//
//   GENERATE_BRAND=1 flutter test tool/brand/generate_brand_assets_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/ui/brand/kanthaka_logo.dart';

const _blue = Color(0xFF4FCDFF);

/// Renders the logo at [fraction] of a [px] square, on [background] (null =
/// transparent), centred.
Future<void> _png(String path, int px, double fraction,
    {Color? background}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  if (background != null) {
    canvas.drawRect(Rect.fromLTWH(0, 0, px.toDouble(), px.toDouble()),
        Paint()..color = background);
  }
  final logo = px * fraction;
  canvas.translate((px - logo) / 2, (px - logo) / 2);
  const KanthakaLogoPainter(color: _blue).paint(canvas, Size.square(logo));
  final image = await rec.endRecording().toImage(px, px);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(data!.buffer.asUint8List());
}

void main() {
  testWidgets('generate brand assets', (tester) async {
    if (Platform.environment['GENERATE_BRAND'] != '1') return;
    await tester.runAsync(() async {
      const black = Color(0xFF000000);
      await _png('assets/brand/kanthaka-logo.png', 512, 1);
      // Web: favicon, any-purpose icons, maskable icons (logo inside the 80 %
      // safe zone of the full-bleed black square).
      await _png('web/favicon.png', 64, 0.9);
      for (final s in [192, 512]) {
        await _png('web/icons/Icon-$s.png', s, 0.72, background: black);
        await _png('web/icons/Icon-maskable-$s.png', s, 0.56,
            background: black);
      }
      // Android: legacy launcher icons and adaptive foreground layers (108 dp
      // canvas, 66 dp safe zone: the logo takes 50 % of the canvas).
      const legacy = {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192
      };
      for (final e in legacy.entries) {
        final dir = 'android/app/src/main/res/mipmap-${e.key}';
        await _png('$dir/ic_launcher.png', e.value, 0.7, background: black);
        await _png('$dir/ic_launcher_foreground.png',
            (e.value * 108 / 48).round(), 0.5);
      }
      // macOS app icon set.
      for (final s in [16, 32, 64, 128, 256, 512, 1024]) {
        await _png(
            'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$s.png',
            s,
            0.7,
            background: black);
      }
    });
  });
}
