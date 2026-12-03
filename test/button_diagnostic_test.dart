import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vehicle_mobile/l10n/app_localizations.dart';
import 'package:vehicle_mobile/services/dispatch/button_diagnostics.dart';
import 'package:vehicle_mobile/ui/debug/button_diagnostic_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

const _channel = MethodChannel('test/button_diag');

void _mockNative(List<String> calls) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    calls.add(call.method);
    if (call.method == 'snapshot') return <String>['audio mode=NORMAL'];
    return null;
  });
}

Future<void> _nativeEvent(Map<String, Object?> args) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
          _channel.name,
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall('event', args)),
          (_) {});
}

void main() {
  test('log exports a header and one tab-separated line per entry', () {
    final log = ButtonDiagnosticLog()
      ..add('intent', 'VOICE_COMMAND', at: DateTime.utc(2026, 12, 3, 10, 0, 1))
      ..add('media_key', 'KEYCODE_HEADSETHOOK (79) DOWN',
          at: DateTime.utc(2026, 12, 3, 10, 0, 2));
    final text = log.export(header: 'Redmi, intercom X');
    final lines = text.trim().split('\n');
    expect(lines[0], startsWith('# vehicle-mobile button diagnostic'));
    expect(lines[1], '# Redmi, intercom X');
    expect(lines[3], '2026-12-03T10:00:01.000Z\tintent\tVOICE_COMMAND');
    expect(lines[4], contains('KEYCODE_HEADSETHOOK'));
    log.clear();
    expect(log.entries, isEmpty);
  });

  test('native events land in the log with their timestamp', () async {
    final calls = <String>[];
    _mockNative(calls);
    final diag = ButtonDiagnostics(channel: _channel, supported: true);
    await diag.start();
    expect(calls, ['start', 'snapshot']);
    expect(diag.log.entries.single.detail, 'audio mode=NORMAL');
    await _nativeEvent({'source': 'intent', 'detail': 'ASSIST', 'tsMs': 1000});
    expect(diag.log.entries.last.source, 'intent');
    expect(diag.log.entries.last.at.millisecondsSinceEpoch, 1000);
    await diag.stop();
    expect(calls.last, 'stop');
  });

  test('unsupported platform logs one line and touches no channel', () async {
    final diag = ButtonDiagnostics(channel: _channel, supported: false);
    await diag.start();
    await diag.snapshot();
    await diag.stop();
    expect(diag.log.entries.length, 1);
  });

  testWidgets('the page lists events newest first and clears', (tester) async {
    final calls = <String>[];
    _mockNative(calls);
    final diag = ButtonDiagnostics(channel: _channel, supported: true);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: ButtonDiagnosticScreen(diagnostics: diag),
    ));
    await tester.pump();
    expect(find.text('Button diagnostic'), findsOneWidget);
    await _nativeEvent(
        {'source': 'media_key', 'detail': 'KEYCODE_VOICE_ASSIST (231) DOWN'});
    await tester.pump();
    expect(find.textContaining('KEYCODE_VOICE_ASSIST', findRichText: true),
        findsOneWidget);
    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(find.textContaining('KEYCODE_VOICE_ASSIST', findRichText: true),
        findsNothing);
    expect(find.text('Nothing yet. Press the button.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last, 'stop');
  });
}
