import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:vehicle_mobile/services/alerts/alert_voice.dart';
import 'package:vehicle_mobile/ui/assistant/ride_voice_view.dart' show ListeningIndicator;
import 'package:vehicle_mobile/ui/telemetry/signal_readout.dart';
import 'package:vehicle_mobile/ui/widgets/readout_overlay.dart';
import 'package:vehicle_mobile/ui/brand/kanthaka_logo.dart';
import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/l10n/rider_format.dart';
import 'package:vehicle_mobile/models/app_notification.dart';
import 'package:vehicle_mobile/models/live_alert.dart';
import 'package:vehicle_mobile/services/alerts/alert_controller.dart';
import 'package:vehicle_mobile/services/app_update/app_update_controller.dart';
import 'package:vehicle_mobile/services/recording_activity.dart';
import 'package:vehicle_mobile/ui/settings/app_update_section.dart';
import 'package:vehicle_mobile/ui/notifications/notifications_screen.dart';
import 'package:vehicle_mobile/ui/widgets/alert_banner.dart';
import 'package:vehicle_mobile/models/rider_input.dart';
import 'package:vehicle_mobile/services/app_settings.dart';
import 'package:vehicle_mobile/services/notifications/local_notifier.dart';
import 'package:vehicle_mobile/services/notifications/notification_center.dart';
import 'package:vehicle_mobile/services/notifications/platform_notifications.dart';
import 'package:vehicle_mobile/services/voice/critical_announcer.dart';
import 'package:vehicle_mobile/services/voice/intercom_audio.dart';
import 'package:vehicle_mobile/services/voice/voice_controller.dart';
import 'package:vehicle_mobile/services/voice/voice_ports.dart';
import 'package:vehicle_mobile/services/voice/voice_triggers.dart';
import 'package:vehicle_mobile/ui/assistant/assistant_screen.dart';
import 'package:vehicle_mobile/ui/garage/garage_screen.dart';
import 'package:vehicle_mobile/ui/rides/ride_summary_screen.dart';
import 'package:vehicle_mobile/ui/shell/command_bar.dart';
import 'package:vehicle_mobile/ui/shell/alert_scope.dart';
import 'package:vehicle_mobile/ui/shell/master_detail.dart';
import 'package:vehicle_mobile/ui/shell/ride_destination.dart';
import 'package:vehicle_mobile/ui/shell/shell_scope.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/notifications/notification_scope.dart';
import 'package:vehicle_mobile/ui/phone/phone_tabs.dart';
import 'package:vehicle_mobile/ui/rides/ride_history_screen.dart';
import 'package:vehicle_mobile/ui/settings_screen.dart';
import 'package:vehicle_mobile/ui/theme/layout.dart';

/// Top-level destinations (D-130 item 2). Ride exists on the phone only.
enum ShellTab { ride, garage, logbook, assistant }

/// Navigation shell (D-130 item 2): Ride (phone only), Garage, Logbook and
/// Assistant; Settings from the header (phone) or the rail (600 px up). Below
/// 600 px a bottom bar; 600-900 px a rail with single panes; from 900 px a rail
/// with list + detail panes, the assistant as a side panel and a Ctrl/Cmd+K
/// command bar. The Ride destination keeps its recording alive once opened and
/// the Assistant keeps its conversation while the shell lives.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.phoneTabs,
    this.voiceBus,
    this.intercom,
    this.voice,
    this.notifications,
    this.localNotifier,
    this.backgroundPull = true,
    this.settingsStore = const AppSettingsStore(),
    this.alerts,
    this.appUpdate,
  });

  /// The in-app updater (D-153); null where there is none (web, desktop,
  /// tests). The shell starts it, feeds it the foreground state and the
  /// riding state, and shows its indicator.
  final AppUpdateController? appUpdate;

  /// Phone-only destinations; null on web and desktop, which hides them.
  final PhoneTabs? phoneTabs;

  /// Where voice triggers (handlebar push-to-talk, the intercom voice-command
  /// button) are routed; defaults to [VoiceTriggerBus.instance].
  final VoiceTriggerBus? voiceBus;

  /// Android audio/intent bridge; defaults to [IntercomAudio.instance].
  final IntercomAudio? intercom;

  /// Voice front end of the assistant tab (tests inject fakes); created here
  /// when null. The shell owns it so critical notifications can be spoken
  /// while another tab is open.
  final VoiceController? voice;

  /// The notification inbox state (D-123); created here when null.
  final NotificationCenter? notifications;

  /// System notifications (Android); null picks the platform one.
  final LocalNotifier? localNotifier;

  /// Host and session source of the server screens (tests inject one).
  final AppSettingsStore settingsStore;

  /// The live alert stream (D-129); created here when null (tests inject one
  /// with a fake stream).
  final AlertController? alerts;

  /// Registers the Android periodic pull; tests switch it off.
  final bool backgroundPull;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  /// Bumped when Settings saves; Record listens to refresh.
  final ValueNotifier<int> _settingsChanged = ValueNotifier<int>(0);
  late final List<ShellTab> _tabs;
  late ShellTab _tab;
  late final Set<ShellTab> _visited;
  late final VoiceTriggerBus _voiceBus;
  late final IntercomAudio _intercom;
  StreamSubscription<RiderInputAction>? _riderInputSubscription;
  late final VoiceController _voice;
  late final bool _ownsVoice;
  late final NotificationCenter _center;
  late final bool _ownsCenter;
  final ValueNotifier<AssistantPrefill?> _prefill = ValueNotifier(null);
  int _prefillSeq = 0;
  bool _panelOpen = false;
  bool _twoPane = false;
  bool _assistantMounted = false;
  String? _selectedRide;
  AppNotification? _selectedNotification;
  late final AlertController _alerts;
  late final bool _ownsAlerts;
  late final CriticalAnnouncer _alertAnnouncer;
  bool _appPaused = false;
  String _localeCode = 'en';
  late final AlertVoice _alertVoice;

  /// Riding mode (T93 item 6, D-151): the bike is moving, so only the Ride
  /// telemetry shows and nothing is reachable by touch.
  bool _riding = false;
  final ValueNotifier<SignalReadout?> _readout = ValueNotifier(null);
  Timer? _readoutTimer;

  /// How long a voice-requested readout stays on the Ride view.
  static const Duration readoutDisplay = Duration(seconds: 8);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsVoice = widget.voice == null;
    _voice = widget.voice ?? VoiceController();
    _ownsCenter = widget.notifications == null;
    _center = widget.notifications ??
        NotificationCenter(
            locale: () => _localeCode,
            announcer: CriticalAnnouncer(
                speak: _voice.speakAlert,
                sentences: () => AnnouncerSentences.fromL10n(context.l10n)));
    _center.start();
    _alertAnnouncer = CriticalAnnouncer(
        speak: _voice.speakAlert,
        sentences: () => AnnouncerSentences.fromL10n(context.l10n));
    _alertVoice = AlertVoice(
      announcer: _alertAnnouncer,
      stopSpeaking: _voice.stopSpeaking,
      whenIdle: _whenVoiceIdle,
      onSpeechStart: (a) {
        if (kDebugMode) {
          debugPrint('alert latency ${a.key}: speech start '
              '${_alerts.sinceReceived(a.key)?.inMilliseconds} ms after receipt');
        }
      },
    );
    _ownsAlerts = widget.alerts == null;
    _alerts = widget.alerts ??
        AlertController(
          settingsStore: widget.settingsStore,
          onReconnect: _center.refresh,
          locale: () => _localeCode,
          onSpeak: (a) => _alertVoice(a),
        );
    RecordingActivity.active.addListener(_syncAlertStream);
    _alerts.start();
    unawaited(_setUpSystemNotifications());
    _voiceBus = widget.voiceBus ?? VoiceTriggerBus.instance;
    _intercom = widget.intercom ?? IntercomAudio.instance;
    final phone = widget.phoneTabs != null;
    _tabs = phone
        ? const [
            ShellTab.ride,
            ShellTab.garage,
            ShellTab.logbook,
            ShellTab.assistant
          ]
        : const [ShellTab.garage, ShellTab.logbook, ShellTab.assistant];
    // The computer opens on the assistant, the phone on the ride.
    _tab = phone ? ShellTab.ride : ShellTab.assistant;
    _visited = {_tab};
    _assistantMounted = _tab == ShellTab.assistant;

    // Voice triggers bring the assistant to the front: the handlebar button
    // (phone, BLE) and the intercom's voice-command button (Android intent).
    _voiceBus.onNeedAssistant = () {
      if (!mounted) return;
      if (_riding) {
        // Riding: the assistant listens in the background, no screen change.
        if (!_assistantMounted) setState(() => _assistantMounted = true);
        return;
      }
      Navigator.of(context).popUntil((route) => route.isFirst);
      _select(ShellTab.assistant);
    };
    _riderInputSubscription = widget.phoneTabs?.riderInputActions
        ?.listen((action) => _voiceBus.emit(triggerOfRiderInput(action)));
    unawaited(bindVoiceCommandIntent(_intercom, _voiceBus));
    final moving = widget.phoneTabs?.moving;
    widget.appUpdate?.movingSource = moving;
    unawaited(widget.appUpdate?.start());
    if (moving != null) {
      moving.addListener(_onMovingChanged);
      _riding = moving.value;
      if (_riding) _assistantMounted = true;
    }
  }

  void _onMovingChanged() {
    final moving = widget.phoneTabs?.moving?.value ?? false;
    if (!mounted || moving == _riding) return;
    if (moving) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      _readoutTimer?.cancel();
      setState(() {
        _riding = true;
        _tab = ShellTab.ride;
        _visited.add(ShellTab.ride);
        _assistantMounted = true;
        _panelOpen = false;
      });
    } else {
      _readoutTimer?.cancel();
      _readout.value = null;
      setState(() => _riding = false);
    }
  }

  /// Completes when the voice is neither listening nor speaking (30 s cap).
  Future<void> _whenVoiceIdle() {
    if (_voice.state == VoiceState.idle) return Future<void>.value();
    final done = Completer<void>();
    late final VoidCallback listener;
    Timer? cap;
    void finish() {
      _voice.removeListener(listener);
      cap?.cancel();
      if (!done.isCompleted) done.complete();
    }

    listener = () {
      if (_voice.state == VoiceState.idle) finish();
    };
    _voice.addListener(listener);
    cap = Timer(const Duration(seconds: 30), finish);
    return done.future;
  }

  /// A spoken request while riding, answered from the signal catalog: a large
  /// readout for [readoutDisplay] and the same text spoken. False when no
  /// catalog signal matches, so the text goes to the assistant as usual.
  bool _ridingRequest(String text) {
    final readout = widget.phoneTabs?.readoutFor(text,
        aliases: parseReadoutAliases(context.l10n.readoutAliases));
    if (readout == null) return false;
    _readoutTimer?.cancel();
    _readout.value = readout;
    _readoutTimer = Timer(readoutDisplay, () => _readout.value = null);
    final l = context.l10n;
    final spoken = readout.live
        ? '${readout.label}, ${readout.valueText} ${readout.unitText}'
        : '${readout.label}, ${l.readoutNoValue}';
    unawaited(_voice.speak(spoken));
    return true;
  }

  /// Android: permission (13+), channels and the periodic background pull.
  /// Failing here never affects the app (web and desktop do nothing).
  Future<void> _setUpSystemNotifications() async {
    try {
      final notifier = widget.localNotifier ?? createLocalNotifier();
      await notifier.init();
      await notifier.requestPermission();
      if (widget.backgroundPull) await registerBackgroundPull();
    } catch (_) {
      // Notifications stay in-app.
    }
  }

  /// "Ask the assistant" of a notification or the command bar: back to the
  /// shell, assistant destination, question prefilled (not sent).
  void _askAssistant(String question, String? sessionId) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _prefill.value = AssistantPrefill(++_prefillSeq, question, sessionId);
    _select(ShellTab.assistant);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Speech recognition, the voice and the stored notification texts follow
    // the app language.
    final before = _localeCode;
    _localeCode = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    _voice.localeTag = voiceTagFor(_localeCode);
    if (_localeCode != before) {
      // The server writes the alert and inbox texts: ask again.
      _alerts.restart();
      unawaited(_center.refresh(full: true));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _center.resumed();
    widget.appUpdate?.setForeground(state == AppLifecycleState.resumed);
    _appPaused = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    _syncAlertStream();
  }

  /// The alert stream runs while the app is in the foreground and, on Android,
  /// while a recording is running (D-129 item 4).
  void _syncAlertStream() {
    final keep = RecordingActivity.active.value &&
        defaultTargetPlatform == TargetPlatform.android;
    if (_appPaused && !keep) {
      _alerts.stop();
    } else {
      _alerts.start();
    }
  }

  /// A tap on the banner: the Garage inbox detail of the stored entry.
  Future<void> _openAlert(LiveAlert alert) async {
    if (_riding) return;
    AppNotification? find() {
      for (final n in _center.items) {
        if (n.id == alert.id) return n;
      }
      return null;
    }

    var n = alert.id == null ? null : find();
    if (n == null && alert.id != null) {
      await _center.refresh();
      n = find();
    }
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _select(ShellTab.garage);
    if (n == null) return;
    _center.markRead(n.id);
    if (_twoPane) {
      setState(() => _selectedNotification = n);
    } else {
      final shown = n;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => NotificationScope(
          center: _center,
          onAsk: _askAssistant,
          child: NotificationDetailScreen(notification: shown),
        ),
      ));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    RecordingActivity.active.removeListener(_syncAlertStream);
    if (_ownsAlerts) {
      _alerts.dispose();
    } else {
      _alerts.stop();
    }
    _center.stop();
    if (_ownsCenter) _center.dispose();
    if (_ownsVoice) _voice.dispose();
    _prefill.dispose();
    widget.phoneTabs?.moving?.removeListener(_onMovingChanged);
    widget.appUpdate?.movingSource = null;
    widget.appUpdate?.stop();
    _readoutTimer?.cancel();
    _readout.dispose();
    _riderInputSubscription?.cancel();
    _voiceBus.onNeedAssistant = null;
    _intercom.stopListeningVoiceCommand();
    widget.phoneTabs?.dispose();
    _settingsChanged.dispose();
    super.dispose();
  }

  void _select(ShellTab tab) {
    if (_riding) return;
    setState(() {
      _tab = tab;
      _visited.add(tab);
      if (tab == ShellTab.assistant) _assistantMounted = true;
    });
  }

  void _togglePanel() => setState(() {
        _panelOpen = !_panelOpen;
        if (_panelOpen) _assistantMounted = true;
      });

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NotificationScope(
        center: _center,
        onAsk: _askAssistant,
        child: SettingsScreen(
            store: widget.settingsStore,
            appUpdate: widget.appUpdate,
            onSaved: () => _settingsChanged.value++),
      ),
    ));
  }

  void _openRide(String sessionId) => setState(() => _selectedRide = sessionId);

  void _openNotification(AppNotification n) =>
      setState(() => _selectedNotification = n);

  void _openCommandBar() {
    final l = context.l10n;
    final wide = Breakpoints.isWide(MediaQuery.sizeOf(context).width);
    showCommandBar(context, (query) {
      final q = query.toLowerCase();
      final all = <ShellCommand>[
        for (final tab in _tabs)
          ShellCommand(
            label: l.commandGoTo(_label(l, tab)),
            icon: _entry(tab).$1,
            run: () => _select(tab),
          ),
        ShellCommand(
          label: l.commandGoTo(l.navSettings),
          icon: Icons.tune,
          run: _openSettings,
        ),
        if (wide && _tab != ShellTab.assistant)
          ShellCommand(
            label: _panelOpen ? l.commandClosePanel : l.commandOpenPanel,
            icon: Icons.view_sidebar_outlined,
            run: _togglePanel,
          ),
      ];
      final matches = q.isEmpty
          ? all
          : all.where((c) => c.label.toLowerCase().contains(q)).toList();
      return [
        ...matches,
        if (query.isNotEmpty)
          ShellCommand(
            label: l.commandAsk(l.assistantName, query),
            icon: Icons.keyboard_return,
            run: () => _askAssistant(query, null),
          ),
      ];
    });
  }

  static String _label(AppLocalizations l, ShellTab tab) => switch (tab) {
        ShellTab.ride => l.navRide,
        ShellTab.garage => l.navGarage,
        ShellTab.logbook => l.navLogbook,
        ShellTab.assistant => l.navAssistant,
      };

  static (IconData, IconData) _entry(ShellTab tab) => switch (tab) {
        ShellTab.ride => (Icons.speed_outlined, Icons.speed),
        ShellTab.garage => (Icons.garage_outlined, Icons.garage),
        ShellTab.logbook => (Icons.menu_book_outlined, Icons.menu_book),
        ShellTab.assistant => (Icons.graphic_eq, Icons.graphic_eq),
      };

  Widget _build(ShellTab tab) {
    switch (tab) {
      case ShellTab.ride:
        return RideDestination(
            phone: widget.phoneTabs!,
            settingsChanged: _settingsChanged,
            riding: _riding);
      case ShellTab.garage:
        return GarageScreen(
          settingsStore: widget.settingsStore,
          twoPane: _twoPane,
          selected: _selectedNotification,
          onOpenNotification: _openNotification,
        );
      case ShellTab.logbook:
        final id = _selectedRide;
        final history = RideHistoryScreen(
          settingsStore: widget.settingsStore,
          onOpenRide: _twoPane ? _openRide : null,
        );
        if (!_twoPane) return history;
        return MasterDetail(
          master: history,
          detail: id == null
              ? null
              : RideSummaryScreen(
                  key: ValueKey(id),
                  sessionId: id,
                  settingsStore: widget.settingsStore),
          emptyMessage: context.l10n.logbookSelectRide,
        );
      case ShellTab.assistant:
        return AssistantScreen(
            settingsStore: widget.settingsStore,
            voice: _voice,
            voiceBus: _voiceBus,
            prefill: _prefill,
            moving: widget.phoneTabs?.moving,
            onRidingRequest: _ridingRequest);
    }
  }

  Widget _rail(AppLocalizations l, bool wide, int railIndex) {
    final others = _tabs;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: IntrinsicHeight(
            child: NavigationRail(
              leading: Padding(
                padding:
                    const EdgeInsets.only(top: Spacing.lg, bottom: Spacing.md),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const KanthakaLogo(size: 32),
                    const SizedBox(height: Spacing.xs),
                    Text(
                      l.assistantName.toUpperCase(),
                      style: titleFace(12, FontWeight.w700,
                          color: context.vehicle.accent, letterSpacing: 1.4),
                    ),
                  ],
                ),
              ),
              selectedIndex: railIndex,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (i) => _select(others[i]),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (wide && _tab != ShellTab.assistant)
                          _RailAction(
                            icon: Icons.view_sidebar_outlined,
                            label: _panelOpen
                                ? l.panelToggleClose
                                : l.panelToggleOpen,
                            showLabel: false,
                            active: _panelOpen,
                            onTap: _togglePanel,
                          ),
                        if (wide)
                          _RailAction(
                            icon: Icons.search,
                            label: commandBarShortcutText(l),
                            onTap: _openCommandBar,
                          ),
                        _RailAction(
                          icon: Icons.tune,
                          label: l.navSettings,
                          onTap: _openSettings,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              destinations: [
                for (final tab in others)
                  NavigationRailDestination(
                    icon: Icon(_entry(tab).$1),
                    selectedIcon: Icon(_entry(tab).$2),
                    label: Text(_label(l, tab)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.vehicle;
    final index = _tabs.indexOf(_tab);
    final width = MediaQuery.sizeOf(context).width;
    final wide = Breakpoints.isWide(width);
    final railLayout = Breakpoints.usesRail(width);

    // List + detail panes need the main area's width before it is laid out:
    // the window minus the rail (80 + 1 px divider) and the side panel.
    final railWidth = railLayout ? 81.0 : 0.0;
    final panelShown = wide && _tab != ShellTab.assistant && _panelOpen;
    // Any rail layout that fits two panes gets them, so a phone in landscape
    // (about 850-900 px) also shows list + detail (T93).
    _twoPane = railLayout &&
        MasterDetail.fits(width - railWidth - (panelShown ? 400 : 0));
    final others = [
      for (final tab in _tabs)
        if (tab != ShellTab.assistant) tab
    ];
    final mainStack = IndexedStack(
      index: _tab == ShellTab.assistant ? 0 : others.indexOf(_tab),
      children: [
        for (final tab in others)
          if (_visited.contains(tab))
            KeyedSubtree(key: ValueKey(tab), child: _build(tab))
          else
            const SizedBox.shrink(),
      ],
    );

    final content = LayoutBuilder(builder: (context, c) {
      final avail = c.maxWidth;
      final assistantFull = _tab == ShellTab.assistant;
      final showPanel = wide && !assistantFull && _panelOpen;
      const panelWidth = 400.0;
      final mainWidth =
          assistantFull ? 0.0 : (showPanel ? avail - panelWidth : avail);
      final assistantWidth =
          assistantFull ? avail : (showPanel ? panelWidth : 0.0);
      return Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: mainWidth,
            child: Offstage(offstage: assistantFull, child: mainStack),
          ),
          if (_assistantMounted)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: assistantWidth == 0 ? avail : assistantWidth,
              child: Offstage(
                offstage: assistantWidth == 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: showPanel
                        ? Border(left: BorderSide(color: t.hairline))
                        : null,
                  ),
                  child: KeyedSubtree(
                      key: const ValueKey('assistant'),
                      child: _build(ShellTab.assistant)),
                ),
              ),
            ),
        ],
      );
    });

    final Widget scaffold;
    if (_riding) {
      // Riding mode: telemetry only, no navigation by touch.
      scaffold = Scaffold(body: content);
    } else if (railLayout) {
      scaffold = Scaffold(
        body: Row(
          children: [
            _rail(l, wide, index),
            VerticalDivider(width: 1, thickness: 1, color: t.hairline),
            Expanded(child: content),
          ],
        ),
      );
    } else {
      scaffold = Scaffold(
        body: content,
        bottomNavigationBar: DecoratedBox(
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: t.hairline))),
          child: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (i) => _select(_tabs[i]),
            destinations: [
              for (final tab in _tabs)
                NavigationDestination(
                  icon: Icon(_entry(tab).$1),
                  selectedIcon: Icon(_entry(tab).$2),
                  label: _label(l, tab),
                ),
            ],
          ),
        ),
      );
    }
    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, control: true):
          _openCommandBar,
      const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
          _openCommandBar,
    };
    return AlertScope(
      controller: _alerts,
      child: ShellScope(
        openSettings: _openSettings,
        openCommandBar: _openCommandBar,
        child: NotificationScope(
          center: _center,
          onAsk: _askAssistant,
          child: CallbackShortcuts(
            bindings: shortcuts,
            child: Focus(
              autofocus: true,
              child: ListenableBuilder(
                listenable: _alerts,
                builder: (context, _) {
                  final banner = _alerts.banner;
                  return Column(
                    children: [
                      _AlertBannerSlot(alert: banner, onTap: _openAlert),
                      if (widget.appUpdate != null && !_riding)
                        AppUpdateIndicator(
                            controller: widget.appUpdate!,
                            onTap: _openSettings),
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: MediaQuery.removePadding(
                                context: context,
                                removeTop: banner != null,
                                child: scaffold,
                              ),
                            ),
                            _VoiceOverlays(
                                voice: _voice,
                                readout: _readout,
                                showVoice: _riding ||
                                    _tab != ShellTab.assistant),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Icon + small label button at the foot of the rail.
class _RailAction extends StatelessWidget {
  const _RailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.showLabel = true,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool showLabel;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final t = context.vehicle;
    final color = active ? t.accent : t.textSecondary;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 80,
          height: Spacing.touchTarget + (showLabel ? 16 : 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 24),
              if (showLabel)
                Text(label,
                    style: Theme.of(context)
                        .textTheme
                        .labelMedium!
                        .copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The active alert as a full-width banner on top of every shell screen
/// (D-130 item 4): class colour stripe, one sentence and the value that fired
/// it. It shows for its display time or until the alert clears.
class _AlertBannerSlot extends StatelessWidget {
  const _AlertBannerSlot({required this.alert, required this.onTap});

  final LiveAlert? alert;
  final void Function(LiveAlert alert) onTap;

  @override
  Widget build(BuildContext context) {
    final a = alert;
    return AnimatedSize(
      duration: Motion.standard,
      curve: Motion.curve,
      alignment: Alignment.topCenter,
      child: a == null
          ? const SizedBox(width: double.infinity)
          : ColoredBox(
              color: context.vehicle.surfaceRaised,
              child: Padding(
                padding:
                    EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                child: Builder(builder: (context) {
                  final fmt = RiderFormat.of(context);
                  return AlertBanner(
                    key: ValueKey('alert-banner-${a.key}'),
                    alertClass: a.alertClass == LiveAlertClass.p1
                        ? AlertClass.p1
                        : AlertClass.p2,
                    message: a.text,
                    value: a.value == null ? null : fmt.value(a.value, a.unit),
                    unit: fmt.unit(a.unit),
                    onTap: () => onTap(a),
                  );
                }),
              ),
            ),
    );
  }
}

/// Overlays on top of every screen (T93 items 2 and 6): the glowing Listening
/// indicator while voice capture is active (a distinct Speaking state while an
/// answer is read out) and the voice-requested readout. The parked Assistant
/// screen shows its own voice state, so the indicator hides there.
class _VoiceOverlays extends StatelessWidget {
  const _VoiceOverlays(
      {required this.voice, required this.readout, required this.showVoice});

  final VoiceController voice;
  final ValueListenable<SignalReadout?> readout;
  final bool showVoice;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([voice, readout]),
          builder: (context, _) {
            final r = readout.value;
            final capturing = voice.isListening ||
                voice.state == VoiceState.preparing ||
                voice.state == VoiceState.finishing;
            final speaking = voice.isSpeaking;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (r != null) ReadoutOverlay(readout: r),
                if (showVoice && (capturing || speaking))
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.xl),
                      child: ListeningIndicator(
                          key: ValueKey(capturing ? 'cap' : 'say'),
                          speaking: !capturing),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
