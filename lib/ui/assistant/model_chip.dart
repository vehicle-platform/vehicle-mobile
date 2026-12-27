import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/models/assistant_provider.dart';
import 'package:vehicle_mobile/models/chat_message.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/assistant_provider_client.dart';
import 'package:vehicle_mobile/ui/settings/assistant_model_screen.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';

/// `label · model` of the selected provider (D-127 item 1). The model falls
/// back to the provider's default model when the user never picked one. The
/// server names the local model in English only, so [localLabel] replaces it.
String activeModelText(AssistantChoice choice, List<AssistantProvider> providers,
    {required String localLabel}) {
  final provider = providers.where((p) => p.id == choice.provider).firstOrNull;
  final label =
      choice.isLocal ? localLabel : provider?.label ?? choice.provider;
  final model = (choice.model?.isNotEmpty ?? false)
      ? choice.model
      : provider?.defaultModel;
  return model == null || model.isEmpty
      ? label
      : '$label · ${cleanModelName(model)}';
}

/// Compact chip in the assistant header naming the selected provider and
/// model. Tapping opens [AssistantModelScreen]; the chip reloads when that
/// screen closes. Renders nothing when the host is not set up, signed out or
/// an older server has no `/assistant/provider` route.
class ActiveModelChip extends StatefulWidget {
  const ActiveModelChip({super.key, required this.settingsStore, this.client});

  final AppSettingsStore settingsStore;
  final AssistantProviderClient? client;

  @override
  State<ActiveModelChip> createState() => _ActiveModelChipState();
}

class _ActiveModelChipState extends State<ActiveModelChip> {
  late final AssistantProviderClient _client =
      widget.client ?? AssistantProviderClient();
  (AssistantChoice, List<AssistantProvider>)? _active;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<(String, String)?> _target() async {
    final s = await widget.settingsStore.load();
    final token = s.apiToken ?? '';
    if (!s.isServerConfigured || token.isEmpty) return null;
    return (s.serverBaseUrl!, token);
  }

  Future<void> _load() async {
    (AssistantChoice, List<AssistantProvider>)? active;
    try {
      final target = await _target();
      if (target != null) {
        final choice =
            await _client.current(baseUrl: target.$1, token: target.$2);
        if (choice.isSuccess) {
          final providers =
              await _client.providers(baseUrl: target.$1, token: target.$2);
          active = (choice.value!, providers.value ?? const []);
        }
      }
    } catch (_) {
      active = null;
    }
    if (mounted) setState(() => _active = active);
  }

  Future<void> _open() async {
    final target = await _target();
    if (target == null || !mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => AssistantModelScreen(
            baseUrl: target.$1, token: target.$2, client: _client)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    if (active == null) return const SizedBox.shrink();
    final text = activeModelText(active.$1, active.$2,
        localLabel: context.l10n.assistantModelLocal);
    final t = context.vehicle;
    return Semantics(
      button: true,
      label: context.l10n.assistantModelChipLabel(text),
      child: InkWell(
        key: const ValueKey('active-model-chip'),
        customBorder: vehicleShape(t, cut: Chamfer.cutSmall),
        onTap: _open,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 2),
          decoration: ShapeDecoration(
            shape: vehicleShape(t,
                cut: Chamfer.cutSmall, side: BorderSide(color: t.hairline)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune, size: 12, color: t.textSecondary),
              const SizedBox(width: Spacing.xs),
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall!
                        .copyWith(color: t.textSecondary)),
              ),
              Icon(Icons.chevron_right, size: 14, color: t.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
