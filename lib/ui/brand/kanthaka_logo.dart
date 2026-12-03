import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/theme/layout.dart';

/// The Kanthaka mark (D-152): a badge K with a horse head in negative space.
/// The source is `assets/brand/kanthaka-logo.svg`; flutter_svg cannot render
/// its mask, so the same geometry is drawn here with a difference of paths
/// (no extra dependency, the same pixels on phone and web).
class KanthakaLogo extends StatelessWidget {
  const KanthakaLogo({super.key, this.size = 28, this.color});

  final double size;

  /// Badge colour; defaults to the theme accent (brand blue #4FCDFF in the
  /// cockpit dark theme).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Kanthaka',
      image: true,
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(size),
          painter: KanthakaLogoPainter(color: color ?? context.vehicle.accent),
        ),
      ),
    );
  }
}

/// Paints the mark in the SVG view box (8 8 84 84) scaled to the canvas.
class KanthakaLogoPainter extends CustomPainter {
  const KanthakaLogoPainter(
      {required this.color, this.eye = const Color(0xFF04060A)});

  final Color color;

  /// Colour of the eye and nostril marks.
  final Color eye;

  static const double _box = 84;

  static Path _poly(List<double> xy) {
    final p = Path()..moveTo(xy[0], xy[1]);
    for (var i = 2; i < xy.length; i += 2) {
      p.lineTo(xy[i], xy[i + 1]);
    }
    return p..close();
  }

  /// Badge minus the K stem and the horse head (view-box coordinates).
  static Path buildBadge() {
    final badge = _poly([22, 8, 92, 8, 92, 78, 78, 92, 8, 92, 8, 22]);
    final stem = _poly([20, 19, 27, 12, 36, 12, 36, 88, 20, 88]);
    final head = Path()
      ..moveTo(36, 44)
      ..lineTo(61.6, 12)
      ..lineTo(80.2, 12)
      ..lineTo(74.5, 18.6)
      ..cubicTo(74.2, 17, 73.9, 15.8, 73.5, 14.6)
      ..cubicTo(72.6, 16.8, 71.8, 19.4, 71.2, 22.3)
      ..cubicTo(70.4, 19.5, 68.8, 16.8, 66.6, 14.8)
      ..cubicTo(67, 18.5, 67.6, 22, 68.3, 25.7)
      ..lineTo(45.5, 52)
      ..cubicTo(43.5, 54, 42.5, 57, 43, 60)
      ..cubicTo(43.4, 62.5, 44.5, 64, 46, 64.4)
      ..lineTo(48, 64.9)
      ..lineTo(48.2, 65.8)
      ..cubicTo(49, 66.4, 50, 66.6, 51, 66.6)
      ..lineTo(57, 64.4)
      ..cubicTo(60, 62.4, 65, 62.6, 67, 65.8)
      ..cubicTo(67.8, 67.2, 68, 68.6, 68.4, 70)
      ..lineTo(76, 81.8)
      ..lineTo(70, 88)
      ..lineTo(58, 88)
      ..lineTo(36, 63)
      ..close();
    final cut = Path.combine(PathOperation.union, stem, head);
    return Path.combine(PathOperation.difference, badge, cut);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / _box, size.height / _box);
    canvas.translate(-8, -8);
    canvas.drawPath(buildBadge(), Paint()..color = color);
    final mark = Paint()..color = eye;
    canvas.drawPath(
        _poly([59, 41.6, 67.4, 36.6, 66.4, 40.4, 62.2, 43.2]), mark);
    canvas.save();
    canvas.translate(48, 56.2);
    canvas.rotate(35 * math.pi / 180);
    canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 1.8, height: 4), mark);
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(KanthakaLogoPainter old) =>
      old.color != color || old.eye != eye;
}

/// The logo for the top-left of a phone app bar; null in the rail layout,
/// where the rail header carries it.
Widget? brandLeading(BuildContext context) {
  if (Breakpoints.usesRail(MediaQuery.sizeOf(context).width)) return null;
  return const Padding(
    padding: EdgeInsets.only(left: Spacing.lg),
    child: Align(alignment: Alignment.centerLeft, child: KanthakaLogo()),
  );
}
