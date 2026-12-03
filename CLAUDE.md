# CLAUDE.md — vehicle-mobile

@.claude/PLATFORM-RULES.md

## What this repo is

The phone companion app, in **Flutter** (D-022). Starting point: the legacy `HondaCl250_Telemetry/mobile_app/flutter_app` (BLE client + decoder + dashboard), ported per D-023. Scope: settings, ride history/reports, park-mode alarm notifications, profile selection. Talks to the vehicle over BLE/Wi-Fi via `vehicle-connectivity-node`, and to the `vehicle-server` API for historical data.
- **Bring-up check** (Record screen action on an uploaded session, ride-summary app bar): renders vehicle-server's B0/V0/V1 answer from `GET /sessions/{id}/bringup` (`lib/ui/rides/bringup_screen.dart`, `RideClient.getBringup`) and computes nothing on the phone; a 404 "Not Found" means an older server without the route.
- **Rider assistant "Sürüş Asistanı" (D-121):** `lib/ui/assistant/` + `lib/services/chat_client.dart` (`POST /chat`) + `lib/models/chat_message.dart`. Shows the server's answer, a source badge and the "computed by <tool>" card; computes nothing, adds no safety advice, keeps no history on disk.
- **Cockpit dark theme (D-151, amends D-130 item 1; PROVISIONAL):** black glass `VehicleTokens.dark` (`tokens.dart`: `linkUp` green / `linkDown` red for the link indicator always with its text label, yellow `advisory` P2, red `critical` P1), shape language in `lib/ui/theme/shapes.dart` (chamfered corners, neon glow only on link, active nav item, primary button and alert value; applies when `VehicleTokens.isCockpit`, light and sunlight keep rounded corners), shared widgets in `lib/ui/widgets/cockpit.dart` (`LinkIndicator`, `EdgeRow`, `RevBar`, `ReadoutTick`). The ride glance view shows speed, a segmented rev bar and two readouts only; there is no gear readout (no gear signal in vehicle-defs) and no red zone on the rev bar (no redline in defs).
- **Host list (D-121 item 4):** `lib/models/host.dart`, `lib/services/host_store.dart` (prefs + per-host keystore token, migrates the old single URL/token), `host_resolver.dart` (`GET /health` probe in list order). `AppSettingsStore.load()` returns the active host's URL/token, so every client follows it.
- **Voice (D-121 items 5 and 7, D-047, D-085 item 4):** `lib/services/voice/` (`voice_controller.dart` mic/TTS state machine over `SpeechRecognizerPort`/`SpeechOutputPort`, plugins `speech_to_text` + `flutter_tts`; `intercom_audio.dart` Android method channel `vehicle_mobile/intercom_audio`, Kotlin `IntercomAudio.kt` routes audio to the HFP intercom and also speaks with voice-communication attributes; `voice_triggers.dart` routes handlebar PTT and the `android.intent.action.VOICE_COMMAND` intent to Sürüş Asistanı; `critical_announcer.dart` fixed Turkish `advise_stop` sentence, never via `/chat`). Setting "Cevapları sesli oku" (default on phone, off web/desktop). Handlebar PTT: `lib/models/rider_input.dart` (`RiderInputTracker`, generated `BleRiderInput*` only) fed by `ble_service.dart`; hold-to-talk of any length (firmware `longPress` ignored), release sends, an empty tap repeats the last answer, an empty long hold does nothing. An HFP session pauses intercom group talk like a call. Voice never touches a safety path; the live high-severity fault announcement waits for a live fault source.
- **Web + macOS (D-121 item 3):** phone-only tabs (BLE, record, diagnostics) sit behind `lib/ui/phone/phone_tabs_factory.dart` (conditional import; the web build never sees `dart:io`/BLE). Computer shows Assistant, Rides, Faults, Settings. CI builds web with `--base-href /app/`.
- **Responsive rule (by WIDTH, not platform):** < 600 px bottom NavigationBar, full-width content, 16 px gutters (also a phone browser/narrow window); 600-1024 NavigationRail; > 1024 rail + centred column (720 px Assistant, 960 px lists). `lib/ui/theme/layout.dart` (`Breakpoints`, `ContentWidth`, `ContentColumn`, `EmptyState`), spacing scale `Spacing` 4/8/12/16/24/32 in `app_theme.dart`.
- **Login (D-122):** `lib/services/auth_client.dart` (`/auth/login|register|logout|me`, `/vehicles/claim`), `auth_store.dart` (session token in the per-host keystore key, username + vehicles in prefs), `auth_events.dart` (a 401 from any client clears the host session), `lib/ui/auth/` (`AuthGate` shows `LoginScreen` when the active host has no token; the phone may skip it and keeps the app mounted). Settings shows the account, "Araç ekle", "Çıkış yap". Never log tokens or passwords.
- **Assistant model (D-124):** Settings section "Asistan modeli" (signed-in only, hidden on 404): `lib/services/assistant_provider_client.dart` (`/assistant/providers|provider|models|provider/test`), `lib/models/assistant_provider.dart`, `lib/ui/settings/assistant_model_screen.dart` (provider list, consent sheet, key field, model picker, test). The API key is sent once in the PUT body and the field is cleared; it is never stored, logged or prefilled (only the server's `key_hint`). The conversation screen never names a model brand.
- **Notifications (D-123):** `lib/services/notifications_client.dart`, `lib/services/notifications/` (`NotificationStore` last id per host, `NotificationSync`, `NotificationCenter` 60 s poll + badge + critical announcements via `CriticalAnnouncer`, `LocalNotifier`, Android-only `workmanager` periodic pull + `flutter_local_notifications`), `lib/ui/notifications/` (bell in app bars, inbox, detail, "Sürüş Asistanı'na sor"). 404 hides the feature quietly. Plugins: flutter_local_notifications 22.x (BSD-3), workmanager 0.10.x (MIT); Android needs core library desugaring.
- **Bike live and the assistant dispatcher (D-148, T86/T87):** `lib/services/bike_live.dart` (`BikeLiveService` = BLE link up + fresh frame in 3 s, `AutoRideSession` starts the session when live and stops it after a 60 s grace; both PROVISIONAL), `lib/services/ride_session_controller.dart` (recorder shared by the Record screen and the auto driver), `lib/services/dispatch/` (native flag writer, button diagnostic bridge), Kotlin `AssistantInteractionService`/`AssistantSession`/`AssistantDispatcher`/`DispatchPrefs`/`ButtonDiagnostics` (the dispatcher reads the flag natively, never calls the network, forwards when undecidable and never forwards to itself), debug page `lib/ui/debug/button_diagnostic_screen.dart`.

## What this repo is NOT / rules

- **It is not involved in anything safety-critical.** The system works fully without the phone. When the phone connection drops, nothing changes on the vehicle side.
- Everything written from the phone to the vehicle is only a setting/preference (profile, brightness, etc.). Things like the safety threshold or unlocking the immobilizer do not belong in this repo; if asked to add them, ask the user.
- Signal names come from `vehicle-defs` (VSS paths), never hand-written.
- The BLE packet layout of every block (telemetry, IMU, GPS and the D-066 vehicle-signal block; offsets, sizes, versions, sentinels, flag masks, GATT UUIDs, MTU) comes only from the generated Dart path package `vehicle_defs` (`package:vehicle_defs/vehicle_defs.dart`, from `external/vehicle-defs/gen/dart/vehicle_defs`, source `ble/ble_schema.json`, D-061). No schema copy, no hand-written offsets or UUIDs; a layout change is a defs change plus a version bump. After cloning run `git submodule update --init`. The submodule is pinned to a defs release tag (CI checks it).
- `docs/session-format.md` is the contract shared with `vehicle-server`: change CSV columns on both sides together.
- This is the last repo to be set up during bring-up. Don't start development here before the earlier repos have settled.

## Build

```
git submodule update --init
flutter pub get
flutter analyze
flutter test
```

## Context

ARCHITECTURE §5, §7 · `../vehicle-defs/docs/hardware-architecture.md` §5b.4.
