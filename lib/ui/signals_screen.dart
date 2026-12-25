import 'package:flutter/material.dart';

import 'package:vehicle_defs/vehicle_defs.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/ui/shell/master_detail.dart';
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
          final showing = Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Text(context.l10n.sigShowing(shown, all.rows.length),
                style: Theme.of(context).textTheme.bodySmall),
          );
          final rows = <Widget>[];
          for (final group in groups) {
            rows.add(_GroupHeader(
                title: categoryLabel(context.l10n, group.category),
                live: group.liveCount,
                total: group.rows.length));
            for (final row in group.rows) {
              rows.add(Padding(
                padding: const EdgeInsets.only(bottom: Spacing.sm),
                child: _SignalRow(row: row),
              ));
            }
          }
          return LayoutBuilder(builder: (context, constraints) {
            // Landscape phone and wide windows (T93): filters and the
            // category list on the left, the signal rows on the right.
            if (MasterDetail.fits(constraints.maxWidth)) {
              final paneWidth =
                  (constraints.maxWidth * 0.34).clamp(260.0, 340.0).toDouble();
              final t = context.vehicle;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: paneWidth,
                    child: ListView(
                      key: const ValueKey('signals-filter-pane'),
                      padding: const EdgeInsets.fromLTRB(
                          Spacing.lg, Spacing.sm, Spacing.md, Spacing.xl),
                      children: [
                        _SummaryCard(snapshot: snapshot),
                        const SizedBox(height: Spacing.md),
                        _KindChips(
                            kind: _kind,
                            onKind: (k) => setState(() => _kind = k),
                            wrap: true),
                        const SizedBox(height: Spacing.md),
                        _CategoryList(
                          groups: all.groups(kind: _kind),
                          selected: _category,
                          onSelect: (c) => setState(() => _category = c),
                        ),
                      ],
                    ),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: t.hairline),
                  Expanded(
                    child: ListView(
                      key: const ValueKey('signals-rows-pane'),
                      padding: const EdgeInsets.fromLTRB(
                          Spacing.md, Spacing.sm, Spacing.lg, Spacing.xl),
                      children: [showing, ...rows],
                    ),
                  ),
                ],
              );
            }
            final items = <Widget>[
              _SummaryCard(snapshot: snapshot),
              const SizedBox(height: Spacing.md),
              _FilterBar(
                kind: _kind,
                category: _category,
                onKind: (k) => setState(() => _kind = k),
                onCategory: (c) => setState(() => _category = c),
              ),
              showing,
              ...rows,
            ];
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(
                  Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl),
              itemCount: items.length,
              itemBuilder: (context, i) => items[i],
            );
          });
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _KindChips(kind: kind, onKind: onKind),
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

/// The kind filter chips; [wrap] lays them out in lines (side pane) instead
/// of one horizontally scrolling row.
class _KindChips extends StatelessWidget {
  const _KindChips(
      {required this.kind, required this.onKind, this.wrap = false});

  final SignalKindFilter kind;
  final ValueChanged<SignalKindFilter> onKind;
  final bool wrap;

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
    final chips = [
      for (final e in kinds.entries)
        ChoiceChip(
          label: Text(e.value),
          selected: kind == e.key,
          onSelected: (_) => onKind(e.key),
        ),
    ];
    if (wrap) {
      return Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: chips);
    }
    return _ChipRow(children: chips);
  }
}

/// Category list of the side pane: "All" and every category that has rows
/// under the kind filter, with its live/total count; the selected one carries
/// the accent edge (D-151 list rows).
class _CategoryList extends StatelessWidget {
  const _CategoryList(
      {required this.groups, required this.selected, required this.onSelect});

  final List<CategoryGroup> groups;
  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.vehicle;
    final total = groups.fold<int>(0, (n, g) => n + g.rows.length);
    Widget item(String? id, String label, int count) {
      final on = selected == id;
      return InkWell(
        key: ValueKey('signals-cat-${id ?? 'all'}'),
        onTap: () => onSelect(id),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Spacing.touchTarget),
          child: EdgeRow(
            edge: on ? t.accent : null,
            glow: on,
            child: Row(children: [
              Expanded(
                child: Text(label,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall!
                        .copyWith(color: on ? t.accent : t.textPrimary)),
              ),
              Text('$count', style: Theme.of(context).textTheme.labelSmall),
              const SizedBox(width: Spacing.sm),
            ]),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        item(null, l.sigCategoryAll, total),
        for (final g in groups)
          item(g.category.id, categoryLabel(l, g.category), g.rows.length),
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
              Text(upperFor(context, _kindText(l)),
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
