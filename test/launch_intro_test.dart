import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/services/launch_quote_pref.dart';
import 'package:vehicle_mobile/ui/brand/launch_intro.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

const _quote =
    'Attention is the path to the deathless,\ninattention is the path to death.';

Widget _app(Widget home, {bool reduced = false}) => MaterialApp(
      theme: buildAppTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: home,
    );

double _opacity(WidgetTester t, String key) =>
    t.widget<Opacity>(find.byKey(ValueKey(key))).opacity;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('sequence: logo fades in, quote follows, app opens at 4.2 s',
      (t) async {
    await t.pumpWidget(_app(const LaunchGate(child: Text('APP'))));
    await t.pump();
    await t.pump();
    expect(find.text('APP'), findsNothing);
    expect(_opacity(t, 'intro-logo'), lessThan(0.1));
    await t.pump(const Duration(milliseconds: 600));
    expect(_opacity(t, 'intro-logo'), closeTo(0.5, 0.1));
    expect(_opacity(t, 'intro-quote'), 0);
    await t.pump(const Duration(milliseconds: 1600)); // 2.2 s
    expect(_opacity(t, 'intro-logo'), 1);
    expect(_opacity(t, 'intro-quote'), 1);
    expect(find.text(_quote), findsOneWidget);
    expect(find.text('Dhammapada 21'), findsOneWidget);
    for (final text in [_quote, 'Dhammapada 21']) {
      final style = t
          .renderObject<RenderParagraph>(find.text(text))
          .text
          .style!;
      expect(style.decoration ?? TextDecoration.none, TextDecoration.none);
    }
    await t.pump(const Duration(milliseconds: 1900));
    expect(find.text('APP'), findsNothing);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('tap skips the intro', (t) async {
    await t.pumpWidget(_app(const LaunchGate(child: Text('APP'))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byType(LaunchIntro));
    await t.pump();
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('reduced motion: no fade, same timing, tap skips', (t) async {
    await t
        .pumpWidget(_app(const LaunchGate(child: Text('APP')), reduced: true));
    await t.pump();
    await t.pump();
    expect(_opacity(t, 'intro-logo'), 1);
    expect(_opacity(t, 'intro-quote'), 0);
    await t.pump(const Duration(milliseconds: 1300));
    expect(_opacity(t, 'intro-quote'), 1);
    await t.pump(const Duration(milliseconds: 3000));
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('skipped when the bike is already known to be moving', (t) async {
    final moving = ValueNotifier<bool>(true);
    await t
        .pumpWidget(_app(LaunchGate(moving: moving, child: const Text('APP'))));
    await t.pump();
    await t.pump();
    expect(find.text('APP'), findsOneWidget);
    expect(find.byType(LaunchIntro), findsNothing);
  });

  testWidgets('ends when the bike starts moving during the intro', (t) async {
    final moving = ValueNotifier<bool>(false);
    await t
        .pumpWidget(_app(LaunchGate(moving: moving, child: const Text('APP'))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(LaunchIntro), findsOneWidget);
    moving.value = true;
    await t.pump();
    expect(find.text('APP'), findsOneWidget);
  });

  testWidgets('switched off in settings: no intro', (t) async {
    SharedPreferences.setMockInitialValues({LaunchQuotePref.key: false});
    await t.pumpWidget(_app(const LaunchGate(child: Text('APP'))));
    await t.pump();
    await t.pump();
    expect(find.text('APP'), findsOneWidget);
    expect(find.byType(LaunchIntro), findsNothing);
  });

  testWidgets('Turkish quote', (t) async {
    await t.pumpWidget(MaterialApp(
      locale: const Locale('tr'),
      theme: buildAppTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const LaunchGate(child: Text('APP')),
    ));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Dikkat'), findsOneWidget);
  });
}
