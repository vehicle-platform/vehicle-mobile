import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vehicle_mobile/ui/live_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/cockpit.dart';

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
      theme: theme ?? buildAppTheme(),
      localizationsDelegates: const [],
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  test('dark tokens are the approved cockpit values (D-151)', () {
    const t = VehicleTokens.dark;
    expect(t.background, const Color(0xFF04060A));
    expect(t.accent, const Color(0xFF4FCDFF));
    expect(t.linkUp, const Color(0xFF3DFF9A));
    expect(t.linkDown, const Color(0xFFFF5470));
    expect(t.advisory, const Color(0xFFFFE04A));
    expect(t.critical, const Color(0xFFFF5470));
    expect(t.isCockpit, isTrue);
    expect(VehicleTokens.light.isCockpit, isFalse);
    expect(VehicleTokens.sunlight.isCockpit, isFalse);
  });

  test('dark theme uses chamfered buttons, light keeps rounded ones', () {
    final dark = buildAppTheme();
    final light = buildAppTheme(brightness: Brightness.light);
    final darkShape = dark.filledButtonTheme.style!.shape!.resolve({});
    final lightShape = light.filledButtonTheme.style!.shape!.resolve({});
    expect(darkShape, isA<BeveledRectangleBorder>());
    expect(lightShape, isA<RoundedRectangleBorder>());
  });

  test('rev bar lights the segments up to the fraction', () {
    expect(RevBar.litSegments(null), 0);
    expect(RevBar.litSegments(0), 0);
    expect(RevBar.litSegments(0.5), kRevSegments ~/ 2);
    expect(RevBar.litSegments(2), kRevSegments);
  });

  test('rev scale labels are the catalog maximum in thousands', () {
    expect(revScaleLabels(12000), ['0', '3', '6', '9', '12']);
  });

  testWidgets('link indicator always carries a text label', (tester) async {
    await tester
        .pumpWidget(_host(const LinkIndicator(up: true, label: 'Live')));
    expect(find.text('Live'), findsOneWidget);
    await tester
        .pumpWidget(_host(const LinkIndicator(up: false, label: 'Down')));
    expect(find.text('Down'), findsOneWidget);
  });

  testWidgets('rev bar and tick paint without errors', (tester) async {
    await tester.pumpWidget(_host(const SizedBox(
      width: 300,
      child: Column(children: [
        RevBar(fraction: 0.55, scaleLabels: ['0', '6', '12']),
        ReadoutTick(fraction: 0.6),
      ]),
    )));
    expect(tester.takeException(), isNull);
  });
}
