package com.honda.telemetry.cl250

import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent

/**
 * Observers behind the Flutter button diagnostic page (T1/T2 of the voice
 * document). Runs only between [start] and [stop]; everything is logged
 * through [emit] and nothing is changed on the phone.
 *
 * What it can see:
 *  - Activity intents: reported by MainActivity (VOICE_COMMAND, ASSIST) and by
 *    [AssistantSession] when this app is the selected assistant.
 *  - Media-button events: a MediaSession (KEYCODE_HEADSETHOOK,
 *    KEYCODE_MEDIA_PLAY_PAUSE, KEYCODE_VOICE_ASSIST ...), plus key events the
 *    foreground activity receives.
 *  - HFP: headset connection and audio state broadcasts. AT+BVRA is a
 *    standard command the Bluetooth stack handles itself (it launches the
 *    voice-command intent), not a vendor-specific event, so it shows up as the
 *    VOICE_COMMAND/ASSIST entry rather than as its own line.
 *  - Audio route: devices and sample rates. The negotiated SCO codec has no
 *    public API; `bt_wbs=on` (when the vendor exposes it) means wideband
 *    mSBC, otherwise use `adb shell dumpsys bluetooth_manager` (T2).
 */
class ButtonDiagnostics(private val context: Context) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var session: MediaSession? = null
    private var receiver: BroadcastReceiver? = null
    private var deviceCallback: AudioDeviceCallback? = null
    private var running = false

    fun start() {
        if (running) return
        running = true
        active = true
        startMediaSession()
        startReceiver()
        startDeviceCallback()
        emit("info", "diagnostic started, sdk=${Build.VERSION.SDK_INT} device=${Build.MANUFACTURER} ${Build.MODEL}")
    }

    fun stop() {
        if (!running) return
        running = false
        active = false
        try {
            session?.isActive = false
            session?.release()
        } catch (e: Exception) {
            // Already released.
        }
        session = null
        receiver?.let {
            try {
                context.unregisterReceiver(it)
            } catch (e: Exception) {
                // Not registered.
            }
        }
        receiver = null
        deviceCallback?.let { audio.unregisterAudioDeviceCallback(it) }
        deviceCallback = null
    }

    /** A key the foreground activity received (dispatchKeyEvent). */
    fun onKey(event: KeyEvent) {
        if (!running) return
        emit("key_event", describe(event))
    }

    private fun startMediaSession() {
        val s = MediaSession(context, "vehicle_mobile_button_diag")
        s.setCallback(object : MediaSession.Callback() {
            override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                val event = keyEventOf(mediaButtonIntent)
                emit("media_key", if (event != null) describe(event) else "media button intent without key event")
                return true
            }
        })
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE)
                .setState(PlaybackState.STATE_PLAYING, 0L, 1f)
                .build()
        )
        s.isActive = true
        session = s
    }

    @Suppress("DEPRECATION")
    private fun keyEventOf(intent: Intent): KeyEvent? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
        }

    private fun startReceiver() {
        val filter = IntentFilter().apply {
            addAction(BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED)
            addAction(BluetoothHeadset.ACTION_AUDIO_STATE_CHANGED)
            addAction(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED)
            addAction(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        }
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, intent: Intent?) {
                if (intent == null) return
                val detail = when (intent.action) {
                    BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED ->
                        "headset connection " + profileState(intent.getIntExtra(BluetoothProfile.EXTRA_STATE, -1))
                    BluetoothHeadset.ACTION_AUDIO_STATE_CHANGED ->
                        "headset audio " + headsetAudioState(intent.getIntExtra(BluetoothProfile.EXTRA_STATE, -1))
                    AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED ->
                        "sco " + scoState(intent.getIntExtra(AudioManager.EXTRA_SCO_AUDIO_STATE, -1))
                    else -> intent.action ?: "?"
                }
                emit("bluetooth", detail)
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(r, filter, Context.RECEIVER_EXPORTED)
        } else {
            context.registerReceiver(r, filter)
        }
        receiver = r
    }

    private fun startDeviceCallback() {
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                addedDevices?.forEach { emit("audio_route", "added " + describe(it)) }
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                removedDevices?.forEach { emit("audio_route", "removed " + describe(it)) }
            }
        }
        audio.registerAudioDeviceCallback(cb, main)
        deviceCallback = cb
    }

    /** Current audio route and assistant settings, one line each. */
    fun snapshot(): List<String> {
        val lines = ArrayList<String>()
        lines.add("audio mode=${modeName(audio.mode)} scoOn=${audio.isBluetoothScoOn} scoAvailableOffCall=${audio.isBluetoothScoAvailableOffCall}")
        if (Build.VERSION.SDK_INT >= 31) {
            lines.add("communication device=" + (audio.communicationDevice?.let { describe(it) } ?: "none"))
        }
        val wbs = try {
            audio.getParameters("bt_wbs")
        } catch (e: Exception) {
            ""
        }
        lines.add("codec hint: bt_wbs='${wbs}' (on = wideband mSBC, off = narrowband CVSD, empty = not exposed; exact codec via adb dumpsys bluetooth_manager)")
        audio.getDevices(AudioManager.GET_DEVICES_INPUTS).forEach { lines.add("input " + describe(it)) }
        audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).forEach { lines.add("output " + describe(it)) }
        lines.add("selected assistant=" + (DispatchPrefs.currentAssistant(context)?.flattenToShortString() ?: "unreadable"))
        lines.add("previous assistant (stored)=" + (DispatchPrefs.previousAssistant(context)?.flattenToShortString() ?: "none"))
        val recognizer = try {
            Settings.Secure.getString(context.contentResolver, "voice_recognition_service")
        } catch (e: Exception) {
            null
        }
        lines.add("recognition service=" + (recognizer ?: "unreadable"))
        val until = DispatchPrefs.liveUntilMs(context)
        val now = System.currentTimeMillis()
        lines.add("dispatcher bike-live flag=" + (if (until > now) "live (expires in ${until - now} ms)" else "not live"))
        return lines
    }

    private fun describe(event: KeyEvent): String =
        "${KeyEvent.keyCodeToString(event.keyCode)} (${event.keyCode}) " +
            (if (event.action == KeyEvent.ACTION_DOWN) "DOWN" else "UP") +
            " repeat=${event.repeatCount} long=${event.isLongPress} device=${event.deviceId} source=0x${Integer.toHexString(event.source)}"

    private fun describe(d: AudioDeviceInfo): String {
        val rates = d.sampleRates
        return "${typeName(d.type)} '${d.productName}' rates=" + (if (rates.isEmpty()) "any" else rates.joinToString(","))
    }

    private fun typeName(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "BUILTIN_EARPIECE"
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "BUILTIN_SPEAKER"
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "BUILTIN_MIC"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "BLUETOOTH_SCO"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "BLUETOOTH_A2DP"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "WIRED_HEADSET"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "WIRED_HEADPHONES"
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB_HEADSET"
        26 -> "BLE_HEADSET"
        else -> "TYPE_$type"
    }

    private fun modeName(mode: Int): String = when (mode) {
        AudioManager.MODE_NORMAL -> "NORMAL"
        AudioManager.MODE_RINGTONE -> "RINGTONE"
        AudioManager.MODE_IN_CALL -> "IN_CALL"
        AudioManager.MODE_IN_COMMUNICATION -> "IN_COMMUNICATION"
        else -> "MODE_$mode"
    }

    private fun profileState(state: Int): String = when (state) {
        BluetoothProfile.STATE_DISCONNECTED -> "disconnected"
        BluetoothProfile.STATE_CONNECTING -> "connecting"
        BluetoothProfile.STATE_CONNECTED -> "connected"
        BluetoothProfile.STATE_DISCONNECTING -> "disconnecting"
        else -> "state=$state"
    }

    private fun headsetAudioState(state: Int): String = when (state) {
        BluetoothHeadset.STATE_AUDIO_DISCONNECTED -> "disconnected"
        BluetoothHeadset.STATE_AUDIO_CONNECTING -> "connecting"
        BluetoothHeadset.STATE_AUDIO_CONNECTED -> "connected"
        else -> "state=$state"
    }

    private fun scoState(state: Int): String = when (state) {
        AudioManager.SCO_AUDIO_STATE_DISCONNECTED -> "disconnected"
        AudioManager.SCO_AUDIO_STATE_CONNECTING -> "connecting"
        AudioManager.SCO_AUDIO_STATE_CONNECTED -> "connected"
        AudioManager.SCO_AUDIO_STATE_ERROR -> "error"
        else -> "state=$state"
    }

    companion object {
        /** True while a diagnostic page is open. */
        @Volatile
        var active: Boolean = false

        /** Where native events go (the Flutter channel); null when nobody listens. */
        @Volatile
        var forward: ((Map<String, Any>) -> Unit)? = null

        /** Logs one event if a diagnostic page is open. Safe from any thread. */
        fun emit(source: String, detail: String) {
            val target = forward ?: return
            if (!active) return
            target(mapOf("source" to source, "detail" to detail, "tsMs" to System.currentTimeMillis()))
        }
    }
}
