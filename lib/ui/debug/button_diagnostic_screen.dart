import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/dispatch/assistant_switch.dart';
import 'package:vehicle_mobile/services/dispatch/button_diagnostics.dart';
import 'package:vehicle_mobile/ui/settings/assistant_switch_section.dart';
import 'package:vehicle_mobile/ui/telemetry/link_status.dart' show Tone;
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';

/// Debug page for T1/T2 of the voice document: logs which entry fires when
/// the intercom button or a headset key is pressed (Activity intents,
/// media-button events, Bluetooth headset broadcasts) plus the audio route.
/// Observers run only while the page is open.
class ButtonDiagnosticScreen extends StatefulWidget {
  const ButtonDiagnosticScreen({super.key, this.diagnostics, this.switchPort});

  /// Injected by tests; the real one talks to the Android channel.
  final ButtonDiagnostics? diagnostics;

  /// Injected by tests for the assistant switch status block.
  final AssistantSwitchPort? switchPort;

  @override
  State<ButtonDiagnosticScreen> createState() => _ButtonDiagnosticScreenState();
}

class _ButtonDiagnosticScreenState extends State<ButtonDiagnosticScreen> {
  late final ButtonDiagnostics _diag;

  @override
  void initState() {
    super.initState();
    _diag = widget.diagnostics ?? ButtonDiagnostics();
    _diag.start();
  }

  @override
  void dispose() {
    _diag.stop();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _diag.log.export()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.buttonDiagCopied)));
  }

  Future<void> _share() => Share.share(_diag.log.export(),
      subject: 'vehicle-mobile button diagnostic');

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.vehicle;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.buttonDiagTitle),
        actions: [
          IconButton(
              tooltip: l.buttonDiagSnapshot,
              icon: const Icon(Icons.refresh),
              onPressed: _diag.snapshot),
          IconButton(
              tooltip: l.buttonDiagCopy,
              icon: const Icon(Icons.copy),
              onPressed: _copy),
          IconButton(
              tooltip: l.buttonDiagShare,
              icon: const Icon(Icons.ios_share),
              onPressed: _share),
          IconButton(
              tooltip: l.buttonDiagClear,
              icon: const Icon(Icons.delete_outline),
              onPressed: _diag.log.clear),
        ],
      ),
      body: ListenableBuilder(
        listenable: _diag.log,
        builder: (context, _) {
          final entries = _diag.log.entries.reversed.toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl),
            children: [
              InfoBanner(
                  icon: Icons.touch_app,
                  tone: Tone.neutral,
                  text: l.buttonDiagHint),
              const SizedBox(height: Spacing.lg),
              if (_diag.supported)
                AssistantSwitchDiagnostic(port: widget.switchPort),
              if (!_diag.supported)
                Text(l.buttonDiagUnavailable)
              else if (entries.isEmpty)
                Text(l.buttonDiagEmpty,
                    style: TextStyle(color: t.textSecondary)),
              for (final e in entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: '${_time(e.at)}  ',
                            style: TextStyle(color: t.textSecondary)),
                        TextSpan(
                            text: '${e.source}  ',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        TextSpan(text: e.detail),
                      ]),
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 12)),
                ),
            ],
          );
        },
      ),
    );
  }

  static String _time(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = at.millisecond.toString().padLeft(3, '0');
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.$ms';
  }
}
