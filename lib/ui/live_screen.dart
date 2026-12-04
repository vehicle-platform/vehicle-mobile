import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vehicle_defs/vehicle_defs.dart';

import 'package:vehicle_mobile/ui/brand/kanthaka_logo.dart';
import 'package:vehicle_mobile/ui/widgets/sunlight_toggle.dart';
import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/ble_service.dart';
import 'package:vehicle_mobile/services/mark_queue.dart';
import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/ui/shell/alert_scope.dart';
import 'package:vehicle_mobile/ui/shell/shell_scope.dart';
import 'package:vehicle_mobile/ui/telemetry/link_status.dart';
import 'package:vehicle_mobile/ui/telemetry/signal_view.dart';
import 'package:vehicle_mobile/ui/telemetry/telemetry_store.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/cockpit.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';
import 'package:vehicle_mobile/ui/widgets/mark_picker.dart';
import 'package:vehicle_mobile/ui/widgets/readout.dart';

/// Live dashboard: hero speed, RPM and throttle, secondary tiles, and a
/// compact status strip showing which links and sources are healthy.
class LiveScreen extends StatefulWidget {
  const LiveScreen({
    super.key,
    required this.store,
    required this.bleService,
    required this.onOpenRecord,
    this.markQueue,
    this.pickerTimeout = const Duration(seconds: 5),
  });

  final TelemetryStore store;
  final BleService bleService;

  /// Switches the shell to the Record destination.
  final VoidCallback onOpenRecord;

  /// Optional override for testing the offline mark queue.
  final MarkQueue? markQueue;

  /// Auto-close duration for the quick event-mark picker.
  final Duration pickerTimeout;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  /// A scan is running (the scan times out after 15 s in [BleService]).
  bool _connecting = false;
  Timer? _connectTimeout;
  late final MarkQueue _markQueue;
  late final bool _ownsMarkQueue;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
    _ownsMarkQueue = widget.markQueue == null;
    _markQueue = widget.markQueue ?? MarkQueue();
    _markQueue.rejectedCount.addListener(_onMarkRejected);
    // Deliver marks left over from an earlier ride or a killed app.
    unawaited(_markQueue.flush());
  }

  void _onStore() {
    if (_connecting && widget.store.connected) {
      _connectTimeout?.cancel();
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _connectTimeout?.cancel();
    _markQueue.rejectedCount.removeListener(_onMarkRejected);
    if (_ownsMarkQueue) _markQueue.dispose();
    super.dispose();
  }

  void _onMarkRejected() {
    if (!mounted) return;
    _showMarkMessage(context.l10n.rideMarkRejected);
  }

  void _showMarkMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _onMarkPressed() async {
    final selection = await showRideMarkPicker(
      context,
      autoCloseAfter: widget.pickerTimeout,
    );
    if (!mounted || selection == null) return;
    final outcome = await _markQueue.recordAndSend(
      selection.kind,
      note: selection.note,
    );
    // The rider may have left the screen while the request ran: drop the reply.
    if (!mounted) return;
    final l = context.l10n;
    final kindLabel = selection.kind.label(l);
    switch (outcome) {
      case MarkSendOutcome.sent:
        _showMarkMessage(l.rideMarkSaved(kindLabel));
      case MarkSendOutcome.queued:
        _showMarkMessage(
            l.rideMarkQueuedOffline(_markQueue.pendingCount.value, kindLabel));
      case MarkSendOutcome.rejected:
        break; // `_onMarkRejected` already told the rider.
    }
  }

  void _connectOrDisconnect() {
    if (widget.store.connected) {
      widget.bleService.disconnect();
      return;
    }
    if (_connecting) return;
    setState(() => _connecting = true);
    _connectTimeout?.cancel();
    _connectTimeout = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _connecting = false);
    });
    widget.bleService.connectToBike();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // The Ride sub-navigation already names this screen: no title here.
      appBar: AppBar(
        toolbarHeight: 48,
        leading: brandLeading(context),
        leadingWidth: 56,
        actions: [
          const SunlightToggle(),
          IconButton(
            tooltip: context.l10n.rideLiveOpenRecord,
            onPressed: widget.onOpenRecord,
            icon:
                Icon(Icons.fiber_manual_record, color: context.vehicle.record),
          ),
          const HeaderActions(),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final snapshot = widget.store.snapshot;
          return LayoutBuilder(builder: (context, constraints) {
            // Landscape (by aspect, T93): big speed on the left (about 40 %),
            // rev bar and the aligned readouts on the right.
            final landscape =
                constraints.maxWidth > constraints.maxHeight * 1.3;
            if (landscape) return _landscape(context, snapshot);
            final wide = constraints.maxWidth >= 720;
            final main = _mainColumn(context, snapshot);
            final side = _sideColumn(context, snapshot);
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                  Spacing.lg, Spacing.sm, Spacing.lg, Spacing.xl),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: main),
                        const SizedBox(width: Spacing.lg),
                        Expanded(flex: 2, child: side),
                      ],
                    )
                  : Column(children: [
                      main,
                      const SizedBox(height: Spacing.lg),
                      side
                    ]),
            );
          });
        },
      ),
    );
  }

  // ---- main column: link, speed, rev bar, two readouts (glance view) ----

  Widget _landscape(BuildContext context, SignalSnapshot snapshot) {
    final speed = snapshot.byName(VehicleSignalNames.vehicleSpeed);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          Spacing.lg, Spacing.sm, Spacing.lg, Spacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.only(top: Spacing.lg),
              child: speed == null
                  ? const SizedBox.shrink()
                  : _SignalReadout(view: speed, size: ReadoutSize.hero),
            ),
          ),
          const SizedBox(width: Spacing.lg),
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _mainColumn(context, snapshot, includeSpeed: false),
                const SizedBox(height: Spacing.md),
                _sideColumn(context, snapshot, compact: true),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mainColumn(BuildContext context, SignalSnapshot snapshot,
      {bool includeSpeed = true}) {
    final store = widget.store;
    final l = context.l10n;
    final t = context.vehicle;
    final speed = snapshot.byName(VehicleSignalNames.vehicleSpeed);
    final rpm = snapshot.byName(VehicleSignalNames.engineSpeed);
    final coolant = snapshot.byName(VehicleSignalNames.coolantTemp);
    final battery = snapshot.byName(VehicleSignalNames.batteryVoltage);
    final alert = AlertScope.bannerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (store.data.syntheticData == true) ...[
          InfoBanner(
            icon: Icons.science_outlined,
            tone: Tone.error,
            title: l.rideSynthTitle,
            text: l.rideSynthText,
          ),
          const SizedBox(height: Spacing.md),
        ],
        _ConnectionCard(
          store: store,
          connecting: _connecting,
          onPressed: _connectOrDisconnect,
        ),
        const SizedBox(height: Spacing.md),
        if (includeSpeed && speed != null)
          _SignalReadout(view: speed, size: ReadoutSize.hero),
        if (rpm != null) ...[
          const SizedBox(height: Spacing.md),
          RevBar(
            fraction: rpm.isLive ? rpm.fraction : null,
            scaleLabels: revScaleLabels(rpm.signal.max),
            semanticLabel: '${rpm.label} ${rpm.valueText}',
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Text(l.revScaleUnit,
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
        const SizedBox(height: Spacing.md),
        // Max two more readouts, split by a vertical hairline (D-151).
        DecoratedBox(
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: t.hairline))),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (coolant != null)
                  Expanded(child: _GlanceReadout(view: coolant, alert: alert)),
                if (coolant != null && battery != null)
                  VerticalDivider(width: 1, thickness: 1, color: t.hairline),
                if (battery != null)
                  Expanded(child: _GlanceReadout(view: battery, alert: alert)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---- side column: status strip, mark and record ----

  Widget _sideColumn(BuildContext context, SignalSnapshot snapshot,
      {bool compact = false}) {
    final buttons = [
      FilledButton.icon(
        key: const ValueKey('live-mark-button'),
        style: FilledButton.styleFrom(
          backgroundColor: context.vehicle.accent,
          foregroundColor: context.vehicle.onAccent,
          minimumSize: const Size.fromHeight(64),
        ),
        onPressed: _onMarkPressed,
        icon: const Icon(Icons.flag, size: 26),
        label: Text(
          context.l10n.rideMarkButton,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(color: context.vehicle.onAccent),
        ),
      ),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: context.vehicle.record,
          foregroundColor: context.vehicle.onAccent,
          minimumSize: const Size.fromHeight(64),
        ),
        onPressed: widget.onOpenRecord,
        icon: const Icon(Icons.fiber_manual_record),
        label: Text(context.l10n.rideRecordCta),
      ),
    ];
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatusStrip(store: widget.store),
          const SizedBox(height: Spacing.md),
          Row(children: [
            Expanded(child: buttons[0]),
            const SizedBox(width: Spacing.md),
            Expanded(child: buttons[1]),
          ]),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(context.l10n.rideStatusLabel),
        _StatusStrip(store: widget.store),
        const SizedBox(height: Spacing.lg),
        FilledButton.icon(
          key: const ValueKey('live-mark-button'),
          style: FilledButton.styleFrom(
            backgroundColor: context.vehicle.accent,
            foregroundColor: context.vehicle.onAccent,
            minimumSize: const Size.fromHeight(64),
          ),
          onPressed: _onMarkPressed,
          icon: const Icon(Icons.flag, size: 26),
          label: Text(
            context.l10n.rideMarkButton,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: context.vehicle.onAccent),
          ),
        ),
        const SizedBox(height: Spacing.md),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: context.vehicle.record,
            foregroundColor: context.vehicle.onAccent,
            minimumSize: const Size.fromHeight(64),
          ),
          onPressed: widget.onOpenRecord,
          icon: const Icon(Icons.fiber_manual_record),
          label: Text(context.l10n.rideRecordCta),
        ),
      ],
    );
  }
}

/// Scale labels of the rev bar: the catalog maximum in thousands, in four
/// even steps (`0`, `3`, `6`, `9`, `12`).
List<String> revScaleLabels(double max) {
  final thousands = max / 1000;
  return [
    for (var i = 0; i <= 4; i++)
      (thousands * i / 4).toStringAsFixed(thousands * i / 4 % 1 == 0 ? 0 : 1),
  ];
}

/// True when an alert's unit is the unit of [signal] (the app only follows the
/// server's alert; it never decides a threshold).
bool alertMatchesSignal(LiveAlert? alert, SignalView view) {
  final unit = alert?.unit;
  if (unit == null || unit.isEmpty) return false;
  String norm(String u) => displayUnit(u).toLowerCase().replaceAll(' ', '');
  final sig = norm(view.signal.unit);
  final al = norm(unit);
  return sig.isNotEmpty && (sig == al || (sig == '°c' && al == 'c'));
}

/// A readout of the glance view: label, tabular value, progress tick. The
/// value turns yellow (P2) or red (P1) while a server alert of that unit is
/// active; the alert text itself is the banner.
class _GlanceReadout extends StatelessWidget {
  const _GlanceReadout({required this.view, required this.alert});

  final SignalView view;
  final LiveAlert? alert;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final hit = view.isLive && alertMatchesSignal(alert, view);
    final tint = hit
        ? (alert!.alertClass == LiveAlertClass.p1 ? t.critical : t.advisory)
        : null;
    final color = view.isLive ? tint : stateColor(context, view.state);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Spacing.xs, Spacing.sm, Spacing.md, Spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Readout(
            label: view.label,
            value: view.valueText,
            unit: view.unitText,
            size: ReadoutSize.large,
            color: color,
            glow: hit,
          ),
          const SizedBox(height: Spacing.sm),
          ReadoutTick(
              fraction: view.isLive ? (view.fraction ?? 0) : 0,
              color: tint ?? t.accent),
          if (!view.isLive) ...[
            const SizedBox(height: Spacing.sm),
            StateChip(view.state, nrc: view.nrc),
          ],
        ],
      ),
    );
  }
}

/// One live signal as an instrument readout: label, tabular value and unit.
/// The value takes the state colour only when it is not live; a state chip
/// sits under it.
class _SignalReadout extends StatelessWidget {
  const _SignalReadout({required this.view, this.size = ReadoutSize.medium});

  final SignalView view;
  final ReadoutSize size;

  @override
  Widget build(BuildContext context) {
    final live = view.isLive;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Readout(
          label: view.label,
          value: view.valueText,
          unit: view.unitText,
          size: size,
          color: live ? null : stateColor(context, view.state),
        ),
        if (!live) ...[
          const SizedBox(height: Spacing.sm),
          StateChip(view.state, nrc: view.nrc),
        ],
      ],
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard(
      {required this.store, required this.connecting, required this.onPressed});

  final TelemetryStore store;
  final bool connecting;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final connected = store.connected;
    final since = store.sinceLastPacket;
    final String title;
    final String subtitle;
    if (connected) {
      title = store.deviceName ?? l.rideConnected;
      subtitle = since == null
          ? l.rideWaitingFirstPacket
          : l.rideLastPacketAgoSub(formatAge(since.inMilliseconds));
    } else if (connecting) {
      title = l.rideScanningTitle;
      subtitle = l.rideLookingForBike;
    } else {
      title = l.rideNotConnected;
      subtitle = l.rideTapConnect;
    }
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: Spacing.md),
      child: Wrap(
        spacing: Spacing.md,
        runSpacing: Spacing.md,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinkIndicator(up: connected, label: title),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          connected
              ? OutlinedButton.icon(
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(64, 64)),
                  onPressed: onPressed,
                  icon: const Icon(Icons.link_off),
                  label: Text(l.rideDisconnect),
                )
              : FilledButton.icon(
                  style:
                      FilledButton.styleFrom(minimumSize: const Size(64, 64)),
                  onPressed: connecting ? null : onPressed,
                  icon: connecting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.bluetooth_searching),
                  label: Text(connecting ? l.rideScanning : l.rideConnect),
                ),
        ],
      ),
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.store});

  final TelemetryStore store;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final data = store.data;
    final live = store.connected && store.hasPacket;
    final pills = <Widget>[];

    pills.add(StatusPill(
      icon: store.connected
          ? Icons.bluetooth_connected
          : Icons.bluetooth_disabled,
      label: store.connected
          ? (store.deviceName == null
              ? l.rideBleConnected
              : l.rideBleDevice(store.deviceName!))
          : l.rideBleDisconnected,
      tone: store.connected ? Tone.ok : Tone.neutral,
    ));

    pills.add(live
        ? StatusPill(
            icon: data.ecuPresent ? Icons.memory : Icons.error_outline,
            label: data.ecuPresent ? l.rideEcuPresent : l.rideEcuNotFound,
            tone: data.ecuPresent ? Tone.ok : Tone.error,
          )
        : StatusPill(icon: Icons.memory, label: l.rideEcuUnknown));

    final can = live
        ? canStateStatus(data.canBusState, l)
        : StatusText(l.rideCanUnknown, Tone.neutral);
    pills.add(StatusPill(
        icon: Icons.settings_ethernet, label: can.text, tone: can.tone));

    if (live && data.pollerEnabled == false) {
      pills.add(StatusPill(
          icon: Icons.pause_circle_outline,
          label: l.ridePollerOff,
          tone: Tone.warn));
    }

    // Latch flags: shown as alarms when set, one calm pill when both clear.
    if (live) {
      final foreign = data.latchedForeignTester;
      final busOff = data.latchedBusOff;
      if (foreign == true) {
        pills.add(StatusPill(
            icon: Icons.lock, label: l.rideForeignLatched, tone: Tone.error));
      }
      if (busOff == true) {
        pills.add(StatusPill(
            icon: Icons.lock, label: l.rideBusOffLatched, tone: Tone.error));
      }
      if (foreign == false && busOff == false) {
        pills.add(StatusPill(
            icon: Icons.lock_open, label: l.rideLatchesClear, tone: Tone.ok));
      }
      if (data.syntheticData == true) {
        pills.add(StatusPill(
            icon: Icons.science_outlined,
            label: l.rideSyntheticData,
            tone: Tone.error));
      }
    }

    pills.add(StatusPill(
      icon: Icons.vibration,
      label: live
          ? (data.imuActive ? l.rideImuActive : l.rideImuInactive)
          : l.rideImuUnknown,
      tone: live ? (data.imuActive ? Tone.ok : Tone.warn) : Tone.neutral,
    ));

    final gps = gpsStatus(store.gpsLink, store.lastGpsBlock, l);
    pills.add(
        StatusPill(icon: Icons.satellite_alt, label: gps.text, tone: gps.tone));

    return Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: pills);
  }
}
