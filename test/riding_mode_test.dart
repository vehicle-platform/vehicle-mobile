import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';
import 'package:vehicle_mobile/models/rider_input.dart';
import 'package:vehicle_mobile/services/alerts/alert_voice.dart';
import 'package:vehicle_mobile/services/notifications/local_notifier.dart';
import 'package:vehicle_mobile/services/voice/critical_announcer.dart';
import 'package:vehicle_mobile/services/voice/intercom_audio.dart';
import 'package:vehicle_mobile/services/voice/voice_controller.dart';
import 'package:vehicle_mobile/ui/app_shell.dart';
import 'package:vehicle_mobile/ui/phone/phone_tabs.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/readout_overlay.dart';

import 'signal_view_test.dart' show packet;
import 'support/fake_voice.dart';
import 'support/signed_in.dart';

class _FakePhone implements PhoneTabs {
  final ValueNotifier<bool> motion = ValueNotifier(false);

  @override
  Widget live({required VoidCallback onOpenRecord}) => const Text('LIVE VIEW');
  @override
  Widget signals() => const Text('SIGNALS VIEW');
  @override
  Widget record({required ValueListenable<int> settingsChanged}) =>
      const Text('RECORD VIEW');
  @override
  Widget diagnostics() => const Text('DIAG VIEW');
  @override
  Stream<RiderInputAction>? get riderInputActions => null;
  @override
  ValueListenable<bool>? get moving => motion;
  @override
  SignalReadout? readoutFor(String phrase,
          {Map<String, List<String>> aliases = const {}}) =>
      phrase.contains('coolant')
      ? const SignalReadout(
          label: 'Coolant temperature',
          valueText: '92',
          unitText: '°C',
          live: true)
      : null;
  @override
  void dispose() {}
}

Widget _app(_FakePhone phone, VoiceController voice) {
  SharedPreferences.setMockInitialValues({});
  return MaterialApp(
    theme: buildAppTheme(),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: AppShell(
      phoneTabs: phone,
      settingsStore: signedInStore(),
      voice: voice,
      localNotifier: const NoopLocalNotifier(),
      backgroundPull: false,
    ),
  );
}

VoiceController _voice(FakeOutput out) => VoiceController(
      recognizer: FakeRecognizer(),
      output: out,
      intercom: IntercomAudio(supported: false),
    );

void main() {
  readoutLanguageTests();
  testWidgets('riding hides navigation, stopping brings it back',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final phone = _FakePhone();
    await tester.pumpWidget(_app(phone, _voice(FakeOutput()..instant = true)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('SIGNALS'), findsOneWidget);

    phone.motion.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('SIGNALS'), findsNothing);
    expect(find.text('LIVE VIEW'), findsOneWidget);

    phone.motion.value = false;
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('SIGNALS'), findsOneWidget);
  });

  testWidgets('a voice-requested readout shows over Ride for 8 s and is spoken',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final phone = _FakePhone();
    final out = FakeOutput()..instant = true;
    final voice = _voice(out);
    await tester.pumpWidget(_app(phone, voice));
    await tester.pump(const Duration(milliseconds: 50));
    phone.motion.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ReadoutOverlay), findsNothing);

    voice.onTranscript!('show coolant');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ReadoutOverlay), findsOneWidget);
    expect(find.text('92'), findsOneWidget);
    expect(out.spoken.last, contains('Coolant temperature'));

    await tester.pump(const Duration(seconds: 7));
    expect(find.byType(ReadoutOverlay), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ReadoutOverlay), findsNothing);
  });

  testWidgets('the Listening overlay shows on a non-Ride screen',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final phone = _FakePhone();
    final voice = _voice(FakeOutput()..instant = true);
    await tester.pumpWidget(_app(phone, voice));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text('Garage')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('listening-indicator')), findsNothing);
    unawaited(voice.startListening());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('listening-indicator')), findsOneWidget);
    await voice.cancelListening();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('listening-indicator')), findsNothing);
  });

  group('AlertVoice', () {
    LiveAlert alert(String cls, int id) => LiveAlert.tryParse('alert', {
          'event': 'alert',
          'id': id,
          'rule_id': 'R$id',
          'class': cls,
          'severity': 'x',
          'text': 'T$id',
          'speak': true,
        })!;

    test('P1 interrupts, P2 waits for idle and is spoken once', () async {
      final log = <String>[];
      var idle = Completer<void>();
      final voice = AlertVoice(
        announcer: CriticalAnnouncer(speak: (s) async => log.add(s)),
        stopSpeaking: () async => log.add('stop'),
        whenIdle: () => idle.future,
      );
      final p2 = voice(alert('P2', 1));
      await Future<void>.delayed(Duration.zero);
      expect(log, isEmpty, reason: 'P2 queued behind current speech');
      await voice(alert('P1', 2));
      expect(log, ['stop', 'Warning. T2']);
      idle.complete();
      await p2;
      expect(log.last, 'Warning. T1');
      // The same instance again is not repeated.
      idle = Completer<void>()..complete();
      await voice(alert('P2', 1));
      expect(log.where((e) => e == 'Warning. T1').length, 1);
    });
  });

  test('closed vocabulary: catalog signals only, filler words dropped', () {
    final snap = SignalSnapshot.from(packet(), connected: true);
    final r = resolveSignalReadout(snap, 'show the coolant');
    expect(r, isNotNull);
    expect(r!.label.toLowerCase(), contains('coolant'));
    expect(r.live, isTrue);
    expect(resolveSignalReadout(snap, 'show me the'), isNull);
    expect(resolveSignalReadout(snap, 'show flux capacitor'), isNull);
  });
}

void readoutLanguageTests() {
  final snap = SignalSnapshot.from(packet(), connected: true);
  final tr = parseReadoutAliases(lookupAppLocalizations(const Locale('tr')).readoutAliases);

  test('Turkish phrasings resolve through the tr aliases', () {
    String? label(String p) => resolveSignalReadout(snap, p, aliases: tr)?.label;
    expect(label('soğutma göster'), 'Soğutma suyu');
    expect(label('akü voltajı'), 'Akü voltajı');
    expect(label('motor sıcaklığı kaç'), 'Soğutma suyu');
    expect(label('Devir kaç'), 'Motor devri');
    expect(label('uçan daire göster'), isNull);
  });

  test('English works with and without aliases, incl. catalog name words', () {
    expect(resolveSignalReadout(snap, 'coolant temperature')?.label, 'Coolant');
    expect(resolveSignalReadout(snap, 'battery voltage')?.label, 'Battery');
    expect(resolveSignalReadout(snap, 'show coolant', aliases: tr)?.label, 'Coolant');
  });

  test('every alias key is a catalog signal', () {
    final names = snap.signals.map((s) => s.signal.name).toSet();
    expect(tr.keys.every(names.contains), isTrue);
    expect(lookupAppLocalizations(const Locale('en')).readoutAliases, isEmpty);
  });
}
