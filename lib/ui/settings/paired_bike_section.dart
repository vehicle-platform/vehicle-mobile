import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/paired_bike.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';

/// Settings section "Paired bike" (D-157, QUALITY MOB-4): which bike the app
/// connects to, and "Forget" for a new board. Hidden until a bike was paired.
class PairedBikeSection extends StatefulWidget {
  const PairedBikeSection({super.key, this.store = const PairedBikeStore()});

  final PairedBikeStore store;

  @override
  State<PairedBikeSection> createState() => _PairedBikeSectionState();
}

class _PairedBikeSectionState extends State<PairedBikeSection> {
  String? _id;

  @override
  void initState() {
    super.initState();
    // The Settings tab stays mounted while the rider pairs on another tab.
    PairedBikeStore.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    PairedBikeStore.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final id = await widget.store.load();
    if (mounted) setState(() => _id = id);
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    if (id == null) return const SizedBox.shrink();
    final l = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(l.settingsPairedBike),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.settingsPairedBikeId(shortDeviceId(id)),
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: Spacing.xs),
                Text(l.settingsPairedBikeHint,
                    style: theme.textTheme.bodySmall),
                const SizedBox(height: Spacing.sm),
                OutlinedButton(
                  onPressed: widget.store.forget,
                  child: Text(l.settingsPairedBikeForget),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
