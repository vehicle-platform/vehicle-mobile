import 'package:flutter/material.dart';

import 'package:vehicle_defs/vehicle_defs.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/ui/shell/shell_scope.dart';
import 'package:vehicle_mobile/ui/telemetry/all_signals.dart';
import 'package:vehicle_mobile/ui/telemetry/link_status.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/cockpit.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';
import 'package:vehicle_mobile/ui/widgets/readout.dart';

/// Localized label of a category id; a category added to defs later falls back
/// to its English generated label.
String categoryLabel(AppLocalizations l, VehicleSignalCategory c) =>
    switch (c.id) {
      'engine' => l.sigCatEngine,
      'air_intake' => l.sigCatAirIntake,
      'emissions' => l.sigCatEmissions,
      'fuel' => l.sigCatFuel,
      'temperature' => l.sigCatTemperature,
      'electrical' => l.sigCatElectrical,
      'motion' => l.sigCatMotion,
      'dynamics' => l.sigCatDynamics,
      'gps' => l.sigCatGps,
      'diagnostics' => l.sigCatDiagnostics,
      'link_health' => l.sigCatLinkHealth,
      'ride_summary' => l.sigCatRideSummary,
      'health_windows' => l.sigCatHealthWindows,
      'trends' => l.sigCatTrends,
      _ => c.label,
    };

/// Every DID, sensor and derived signal of the generated catalogs, grouped
/// under the category headers in taxonomy order, with a category and a kind
/// filter. A value is shown only if the phone has it (BLE); otherwise the row
/// names where the signal is computed (rt-core or the server).
class SignalsScreen extends StatefulWidget {
  const SignalsScreen({super.key, required this.store});

  final TelemetryStore store;

  @override
  State<SignalsScreen> createState() => _SignalsScreenState();
}

class _SignalsScreenState extends State<SignalsScreen> {
  SignalKindFilter _kind = SignalKindFilter.all;
  String? _category;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // The Ride sub-navigation already names this screen: no title here.
      appBar: AppBar(
        toolbarHeight: 48,
        actions: const [HeaderActions()],
      ),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final store = widget.store;
          final snapshot = store.snapshot;
          final all = AllSignals.from(snapshot,
              gps: store.lastGpsBlock,
              data: store.data,
              connected: store.connected);
          final groups = all.groups(category: _category, kind: _kind);
          final shown = groups.fold<int>(0, (n, g) => n + g.rows.length);
          final items = <Widget>[
            _SummaryCard(snapshot: snapshot),
            const SizedBox(height: Spacing.md),
            _FilterBar(
              kind: _kind,
              category: _category,
              onKind: (k) => setState(() => _kind = k),
              onCategory: (c) => setState(() => _category = c),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text(context.l10n.sigShowing(shown, all.rows.length),
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          ];
          for (final group in groups) {
            items.add(_GroupHeader(
                title: categoryLabel(context.l10n, group.category),
                live: group.liveCount,
                total: group.rows.length));
            for (final row in group.rows) {
              items.add(Padding(
                padding: const EdgeInsets.only(bottom: Spacing.sm),
                child: _SignalRow(row: row),
              ));
            }
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(
                Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl),
            itemCount: items.length,
            itemBuilder: (context, i) => items[i],
          );
        },
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.snapshot});

  final SignalSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final l = context.l10n;
    return SectionCard(
      child: Row(
        children: [
          Expanded(
              child: Readout(
                  label: l.rideSigLive,
                  value: '${snapshot.liveCount}',
                  color: t.live,
                  size: ReadoutSize.large)),
          Expanded(
              child: Readout(
                  label: l.rideSigPolled,
                  value: '${snapshot.polledCount}',
                  size: ReadoutSize.large)),
          Expanded(
              child: Readout(
                  label: l.rideSigCandidates,
                  value: '${snapshot.candidateCount}',
                  color: t.textSecondary,
                  size: ReadoutSize.large)),
        ],
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.kind,
    required this.category,
    required this.onKind,
    required this.onCategory,
  });

  final SignalKindFilter kind;
  final String? category;
  final ValueChanged<SignalKindFilter> onKind;
  final ValueChanged<String?> onCategory;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final kinds = <SignalKindFilter, String>{
      SignalKindFilter.all: l.rideFilterAll,
      SignalKindFilter.polled: l.rideFilterPolled,
      SignalKindFilter.candidates: l.rideFilterCandidates,
      SignalKindFilter.sensors: l.sigFilterSensors,
      SignalKindFilter.derived: l.sigFilterDerived,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ChipRow(children: [
          for (final e in kinds.entries)
            ChoiceChip(
              label: Text(e.value),
              selected: kind == e.key,
              onSelected: (_) => onKind(e.key),
            ),
        ]),
        const SizedBox(height: Spacing.xs),
        _ChipRow(children: [
          ChoiceChip(
            label: Text(l.sigCategoryAll),
            selected: category == null,
            onSelected: (_) => onCategory(null),
          ),
          for (final c in vehicleSignalCategories)
            ChoiceChip(
              label: Text(categoryLabel(l, c)),
              selected: category == c.id,
              onSelected: (_) => onCategory(c.id),
            ),
        ]),
      ],
    );
  }
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final c in children)
            Padding(
                padding: const EdgeInsets.only(right: Spacing.sm), child: c),
        ],
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(
      {required this.title, required this.live, required this.total});

  final String title;
  final int live;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.md, bottom: Spacing.sm),
      child: SectionLabel(title,
          trailing: Text(context.l10n.rideGroupLive(live, total),
              style: Theme.of(context).textTheme.labelSmall)),
    );
  }
}

class _SignalRow extends StatelessWidget {
  const _SignalRow({required this.row});

  final CatalogRow row;

  String _kindText(AppLocalizations l) => switch (row.entry.kind) {
        VehicleSignalKind.did => l.sigKindMeasured,
        VehicleSignalKind.sensor => l.sigKindSensor,
        VehicleSignalKind.derived =>
          l.sigKindDerivedClass(row.entry.signalClass ?? ''),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.vehicle;
    final l = context.l10n;
    final view = row.view;
    final entry = row.entry;
    final live = row.isLive;
    final valueColor =
        live || view == null ? t.textPrimary : stateColor(context, view.state);
    String? detail;
    if (view != null) {
      final signal = view.signal;
      if (signal.isPolled) {
        final poll = l.ridePollEvery(signal.pollPeriodMs ?? 0);
        detail = view.ageMs == null
            ? poll
            : l.rideAgeDetail(formatAge(view.ageMs), poll);
      } else if (view.state == SignalState.notPolled) {
        detail = l.rideNotPolled;
      } else {
        // A catalog candidate the node reports anyway (promoted in newer
        // firmware): there is no poll period in this app's catalog.
        final reported = l.rideReportedByNode;
        detail = view.ageMs == null
            ? reported
            : l.rideAgeDetail(formatAge(view.ageMs), reported);
      }
    } else if (!live) {
      detail = row.source == SignalSource.server
          ? l.sigSourceServer
          : l.sigSourceRtCore;
    }
    final subtitle = entry.did != null ? didHex(entry.did!) : entry.name;
    return EdgeRow(
      edge: live ? t.live : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.label, style: theme.textTheme.titleMedium),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: Spacing.md),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(row.valueText,
                          style: numberFace(28, FontWeight.w600,
                              color: valueColor)),
                      const SizedBox(width: Spacing.xs),
                      Text(row.unitText,
                          style: numberFace(16, FontWeight.w500,
                              color: t.textSecondary)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.md,
            runSpacing: Spacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(_kindText(l).toUpperCase(),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: t.textSecondary, letterSpacing: 0.6)),
              if (view != null) StateChip(view.state, nrc: view.nrc),
              if (detail != null)
                Text(detail, style: theme.textTheme.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}
