import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vehicle_mobile/models/host.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/chat_client.dart';
import 'package:vehicle_mobile/services/host_resolver.dart';
import 'package:vehicle_mobile/services/voice/intercom_audio.dart';
import 'package:vehicle_mobile/services/voice/voice_controller.dart';
import 'package:vehicle_mobile/services/voice/voice_settings.dart';
import 'package:vehicle_mobile/services/voice/voice_triggers.dart';
import 'package:vehicle_mobile/ui/assistant/assistant_screen.dart';
import 'package:vehicle_mobile/ui/assistant/chat_widgets.dart';
import 'package:vehicle_mobile/ui/assistant/ride_voice_view.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

import 'support/fake_voice.dart';
import 'support/memory_secrets.dart';

const _host = Host(id: 'h1', name: 'Bike', baseUrl: 'https://bike.example.com');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

class _Rig {
  _Rig(this.moving, this.voice, this.bus);
  final ValueNotifier<bool> moving;
  final VoiceController voice;
  final VoiceTriggerBus bus;
}

Future<_Rig> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({VoiceSettings.keyReadAnswers: false});
  HostResolver.invalidate();
  final store = AppSettingsStore(secrets: MemorySecrets());
  await store.hosts.saveHosts([_host]);
  await store.hosts.writeToken('h1', 'tok');
  final voice = VoiceController(
    recognizer: FakeRecognizer(),
    output: FakeOutput()..instant = true,
    intercom: IntercomAudio(supported: false),
    ensureMicrophonePermission: () async {},
    finalWait: const Duration(milliseconds: 5),
  );
  final bus = VoiceTriggerBus();
  final client = ChatClient(
      httpClient: MockClient((request) async => http.Response(
          jsonEncode({
            'answer': 'The ride was 12.4 km. It was a calm one.',
            'source': 'llm',
            'tool': {'name': 'get_ride_summary', 'arguments': {}},
            'result': {'distance_km': 12.4},
          }),
          200,
          headers: {'content-type': 'application/json'})));
  final moving = ValueNotifier<bool>(false);
  addTearDown(moving.dispose);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: AssistantScreen(
        settingsStore: store,
        client: client,
        voice: voice,
        voiceBus: bus,
        moving: moving),
  ));
  await tester.pump();
  return _Rig(moving, voice, bus);
}

void main() {
  test('first sentence is the one short line of the riding view', () {
    expect(firstSentence('The ride was 12.4 km. It was calm.'),
        'The ride was 12.4 km.');
    expect(firstSentence('No full stop'), 'No full stop');
    expect(firstSentence('  Hot! Check the fan.'), 'Hot!');
  });

  testWidgets('parked: composer and hold-to-talk bar are shown',
      (tester) async {
    await _pump(tester);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('hold-to-talk')), findsOneWidget);
    expect(find.byType(RideVoiceView), findsNothing);
  });

  testWidgets(
      'moving: voice mode with the key value, no text input and nothing to touch',
      (tester) async {
    final rig = await _pump(tester);
    await tester.enterText(find.byType(TextField), 'how far');
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await _settle(tester);
    expect(find.byType(TranscriptEntry), findsWidgets);

    rig.moving.value = true;
    await _settle(tester);
    expect(find.byType(RideVoiceView), findsOneWidget);
    expect(find.text('12.4'), findsOneWidget);
    expect(find.text('The ride was 12.4 km.'), findsOneWidget);
    expect(find.byKey(const ValueKey('ride-note')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(const ValueKey('hold-to-talk')), findsNothing);
    expect(find.text('HOLD TO TALK'), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(CockpitChip), findsNothing);

    rig.moving.value = false;
    await _settle(tester);
    expect(find.byType(RideVoiceView), findsNothing);
    expect(find.byKey(const ValueKey('hold-to-talk')), findsOneWidget);
  });

  testWidgets(
      'intercom push-to-talk shows the Listening indicator while moving and hides it on release',
      (tester) async {
    final rig = await _pump(tester);
    rig.moving.value = true;
    await _settle(tester);
    expect(find.byKey(const ValueKey('listening-indicator')), findsNothing);

    rig.bus.emit(VoiceTrigger.startListening);
    await _settle(tester);
    expect(rig.voice.isListening, isTrue);
    expect(find.byKey(const ValueKey('listening-indicator')), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);

    rig.bus.emit(VoiceTrigger.stopAndSend);
    await _settle(tester);
    expect(find.byKey(const ValueKey('listening-indicator')), findsNothing);
  });

  testWidgets('stopped: the Listening indicator also shows on push-to-talk',
      (tester) async {
    final rig = await _pump(tester);
    rig.bus.emit(VoiceTrigger.startListening);
    await _settle(tester);
    expect(find.byKey(const ValueKey('listening-indicator')), findsOneWidget);
  });
}
