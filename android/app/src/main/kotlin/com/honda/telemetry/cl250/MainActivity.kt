package com.honda.telemetry.cl250

import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the `vehicle_mobile/intercom_audio` channel (D-121 item 5): audio
 * routing to the rider's Bluetooth intercom and the intercom's voice-command
 * button (`android.intent.action.VOICE_COMMAND`, or ASSIST), the
 * `vehicle_mobile/dispatch` channel (the bike-live flag read by the assistant
 * dispatcher, D-148) and the `vehicle_mobile/button_diag` channel (T1/T2
 * diagnostic page) and the `vehicle_mobile/app_update` channel (in-app updater,
 * D-153).
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var intercom: IntercomAudio? = null
    private var diagChannel: MethodChannel? = null
    private var diag: ButtonDiagnostics? = null
    private var updateChannel: MethodChannel? = null

    /** The app was started by the voice-command intent and Dart has not read it yet. */
    private var pendingVoiceCommand = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingVoiceCommand = isVoiceCommand(intent)
        ButtonDiagnostics.emit("intent", "activity start " + (intent?.action ?: "no action"))
        consume(intent)
    }

    override fun onResume() {
        super.onResume()
        // Remember the selected assistant while it is not this app (D-148:
        // where the dispatcher forwards). Reads only; changes nothing.
        DispatchPrefs.rememberPreviousAssistant(applicationContext)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        diag?.onKey(event)
        return super.dispatchKeyEvent(event)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        ButtonDiagnostics.emit("intent", "activity new intent " + (intent.action ?: "no action"))
        if (isVoiceCommand(intent)) {
            consume(intent)
            channel?.invokeMethod("voiceCommand", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        configureDispatchChannels(flutterEngine)
        configureUpdateChannel(flutterEngine)
        val audio = IntercomAudio(applicationContext)
        intercom = audio
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(audio.headsetConnected())
                "acquire" -> audio.acquire { ok -> result.success(ok) }
                "release" -> {
                    audio.release()
                    result.success(null)
                }
                "speak" -> {
                    val text = call.argument<String>("text")
                    val language = call.argument<String>("language") ?: "tr-TR"
                    if (text.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        audio.speak(text, language) { ok -> result.success(ok) }
                    }
                }
                "stopSpeaking" -> {
                    audio.stopSpeaking()
                    result.success(null)
                }
                "consumeVoiceCommand" -> {
                    val pending = pendingVoiceCommand
                    pendingVoiceCommand = false
                    result.success(pending)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** In-app updater (D-153): versionCode, install permission and PackageInstaller. */
    private fun configureUpdateChannel(flutterEngine: FlutterEngine) {
        val uc = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
        updateChannel = uc
        AppUpdater.statusListener = { status ->
            runOnUiThread { updateChannel?.invokeMethod("installStatus", status) }
        }
        uc.setMethodCallHandler { call, result ->
            when (call.method) {
                "versionCode" -> result.success(AppUpdater.versionCode(applicationContext))
                "versionName" -> result.success(AppUpdater.versionName(applicationContext))
                "canInstall" -> result.success(AppUpdater.canInstall(applicationContext))
                "openInstallSettings" -> result.success(AppUpdater.openInstallSettings(this))
                "install" -> result.success(AppUpdater.install(applicationContext, call.argument<String>("path")))
                else -> result.notImplemented()
            }
        }
    }

    private fun configureDispatchChannels(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, DISPATCH_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setBikeLive" -> {
                    val until = call.argument<Number>("untilMs")?.toLong() ?: 0L
                    DispatchPrefs.setBikeLiveUntil(applicationContext, until)
                    result.success(null)
                }
                // D-148 amendment: automatic default-assistant switch.
                "available" -> result.success(AssistantSwitcher.available(applicationContext))
                "switchToUs" -> result.success(AssistantSwitcher.switchToUs(applicationContext).toMap())
                "restore" -> result.success(AssistantSwitcher.restore(applicationContext).toMap())
                "status" -> result.success(AssistantSwitcher.status(applicationContext))
                else -> result.notImplemented()
            }
        }
        val observer = ButtonDiagnostics(applicationContext)
        diag = observer
        val dc = MethodChannel(messenger, DIAG_CHANNEL)
        diagChannel = dc
        dc.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    ButtonDiagnostics.forward = { event ->
                        runOnUiThread { diagChannel?.invokeMethod("event", event) }
                    }
                    observer.start()
                    result.success(null)
                }
                "stop" -> {
                    observer.stop()
                    ButtonDiagnostics.forward = null
                    result.success(null)
                }
                "snapshot" -> result.success(observer.snapshot())
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        AppUpdater.statusListener = null
        updateChannel?.setMethodCallHandler(null)
        updateChannel = null
        diag?.stop()
        diag = null
        ButtonDiagnostics.forward = null
        diagChannel?.setMethodCallHandler(null)
        diagChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        intercom?.dispose()
        intercom = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** The intercom button arrives as VOICE_COMMAND; ACTION_ASSIST is treated alike. */
    private fun isVoiceCommand(intent: Intent?): Boolean =
        intent?.action == Intent.ACTION_VOICE_COMMAND || intent?.action == Intent.ACTION_ASSIST

    /** Clears the action so a recreated activity does not replay the command. */
    private fun consume(intent: Intent?) {
        if (isVoiceCommand(intent)) intent?.action = Intent.ACTION_MAIN
    }

    companion object {
        private const val CHANNEL = "vehicle_mobile/intercom_audio"
        private const val DISPATCH_CHANNEL = "vehicle_mobile/dispatch"
        private const val DIAG_CHANNEL = "vehicle_mobile/button_diag"
        private const val UPDATE_CHANNEL = "vehicle_mobile/app_update"
    }
}
