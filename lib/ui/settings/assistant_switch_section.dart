import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/dispatch/assistant_switch.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';

/// The adb command that grants the one-time permission.
String assistantSwitchGrantCommand(String? packageName) =>
    'adb shell pm grant ${packageName ?? 'dev.kanthaka.app'} '
    'android.permission.WRITE_SECURE_SETTINGS';

/// Settings switch for the automatic default-assistant switch (D-148
/// amendment) with a status line: ready, active, needs the one-time setup (with
/// the adb command) and the last error.
class AssistantSwitchSection extends StatefulWidget {
  const AssistantSwitchSection({super.key, this.port, this.settings});

  final AssistantSwitchPort? port;
  final AssistantSwitchSettings? settings;

  @override
  State<AssistantSwitchSection> createState() => _AssistantSwitchSectionState();
}

class _AssistantSwitchSectionState extends State<AssistantSwitchSection> {
  late final AssistantSwitchPort _port =
      widget.port ?? ChannelAssistantSwitchPort();
  late final AssistantSwitchSettings _settings =
      widget.settings ?? AssistantSwitchSettings.shared;
  AssistantSwitchStatus? _status;

  @override
  void initState() {
    super.initState();
    _settings.addListener(_refresh);
    _settings.load().then((_) => _refresh());
  }

  @override
  void dispose() {
    _settings.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await _port.status();
    if (!mounted) return;
    setState(() => _status = s);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.vehicle;
    final status = _status;
    final small = Theme.of(context).textTheme.bodySmall;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.settingsAssistantSwitch,
                style: Theme.of(context).textTheme.titleSmall),
            subtitle: Text(l.settingsAssistantSwitchHint, style: small),
            value: _settings.value,
            onChanged: (v) => _settings.setEnabled(v),
          ),
          if (status != null) ...[
            if (!status.available) ...[
              Text(l.assistantSwitchNeedsSetup, style: small),
              const SizedBox(height: Spacing.xs),
              SelectableText(assistantSwitchGrantCommand(status.packageName),
                  style:
                      const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            ] else
              Text(
                  status.ours
                      ? l.assistantSwitchActive
                      : l.assistantSwitchReady,
                  style: small),
          ],
          if (_settings.lastError != null) ...[
            const SizedBox(height: Spacing.xs),
            Text(l.assistantSwitchLastError(_settings.lastError!),
                style: small?.copyWith(color: t.textSecondary)),
          ],
        ],
      ),
    );
  }
}

/// Read-only status lines for the debug page: permission, setting, current and
/// stored assistant component, last error.
class AssistantSwitchDiagnostic extends StatefulWidget {
  const AssistantSwitchDiagnostic({super.key, this.port, this.settings});

  final AssistantSwitchPort? port;
  final AssistantSwitchSettings? settings;

  @override
  State<AssistantSwitchDiagnostic> createState() =>
      _AssistantSwitchDiagnosticState();
}

class _AssistantSwitchDiagnosticState extends State<AssistantSwitchDiagnostic> {
  late final AssistantSwitchPort _port =
      widget.port ?? ChannelAssistantSwitchPort();
  late final AssistantSwitchSettings _settings =
      widget.settings ?? AssistantSwitchSettings.shared;
  AssistantSwitchStatus? _status;

  @override
  void initState() {
    super.initState();
    _port.status().then((s) {
      if (mounted) setState(() => _status = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final s = _status;
    if (s == null) return const SizedBox.shrink();
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12);
    final lines = <String>[
      l.assistantSwitchDiagStatus(
          '${s.available}', '${_settings.value}', '${s.ours}'),
      l.assistantSwitchDiagCurrent(s.current ?? l.assistantSwitchNone),
      l.assistantSwitchDiagStored(s.stored ?? l.assistantSwitchNone),
      if (_settings.lastError != null)
        l.assistantSwitchLastError(_settings.lastError!),
      if (!s.available) assistantSwitchGrantCommand(s.packageName),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.assistantSwitchDiagTitle,
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: Spacing.xs),
          for (final line in lines) SelectableText(line, style: mono),
        ],
      ),
    );
  }
}
