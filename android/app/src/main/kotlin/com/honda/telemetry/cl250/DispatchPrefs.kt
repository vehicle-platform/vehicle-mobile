package com.honda.telemetry.cl250

import android.content.ComponentName
import android.content.Context
import android.provider.Settings

/**
 * The small native state of the assistant dispatcher (D-148). Flutter keeps
 * the "bike live" flag current through the `vehicle_mobile/dispatch` channel;
 * the dispatcher reads it synchronously, with no network call and no Flutter
 * engine (the app process may have just been started by the assistant key).
 */
object DispatchPrefs {
    private const val FILE = "vehicle_mobile_dispatch"
    private const val KEY_LIVE_UNTIL_MS = "bike_live_until_ms"
    private const val KEY_PREVIOUS_ASSISTANT = "previous_assistant"
    private const val KEY_STORED_VALID = "switch_stored_valid"
    private const val KEY_STORED_ASSISTANT = "switch_stored_assistant"
    private const val KEY_STORED_VOICE = "switch_stored_voice_interaction_service"

    /** Secure settings that name the selected digital assistant. */
    const val SETTING_ASSISTANT = "assistant"
    const val SETTING_VOICE = "voice_interaction_service"
    private val ASSISTANT_SETTINGS = listOf(SETTING_ASSISTANT, SETTING_VOICE)

    /** Wall-clock time until which "bike live" holds; 0 = not live. */
    fun setBikeLiveUntil(context: Context, untilMs: Long) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .edit().putLong(KEY_LIVE_UNTIL_MS, untilMs).apply()
    }

    fun liveUntilMs(context: Context): Long =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getLong(KEY_LIVE_UNTIL_MS, 0L)

    /** The flag expires by itself, so a dead app process never reads as live. */
    fun isBikeLive(context: Context, nowMs: Long = System.currentTimeMillis()): Boolean =
        liveUntilMs(context) > nowMs

    /** The component the system currently names as the digital assistant, if readable. */
    fun currentAssistant(context: Context): ComponentName? {
        for (key in ASSISTANT_SETTINGS) {
            val raw = try {
                Settings.Secure.getString(context.contentResolver, key)
            } catch (e: Exception) {
                null
            }
            if (!raw.isNullOrBlank()) {
                ComponentName.unflattenFromString(raw)?.let { return it }
            }
        }
        return null
    }

    /**
     * Remembers the selected assistant while it is not this app, so the
     * dispatcher knows where to forward after the user switched to us. Called
     * whenever the app comes to the foreground. Nothing is written to system
     * settings.
     */
    fun rememberPreviousAssistant(context: Context) {
        val current = currentAssistant(context) ?: return
        if (current.packageName == context.packageName) return
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .edit().putString(KEY_PREVIOUS_ASSISTANT, current.flattenToString()).apply()
    }

    fun previousAssistant(context: Context): ComponentName? =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getString(KEY_PREVIOUS_ASSISTANT, null)
            ?.let { ComponentName.unflattenFromString(it) }
            ?.takeIf { it.packageName != context.packageName }

    /**
     * The assistant settings as they were before the automatic switch to this
     * app (D-148 amendment). A blank value means "no assistant was set".
     */
    data class StoredAssistant(val assistant: String?, val voice: String?)

    fun storeAssistant(context: Context, assistant: String?, voice: String?) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
            .putBoolean(KEY_STORED_VALID, true)
            .putString(KEY_STORED_ASSISTANT, assistant)
            .putString(KEY_STORED_VOICE, voice)
            .apply()
    }

    fun storedAssistant(context: Context): StoredAssistant? {
        val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_STORED_VALID, false)) return null
        return StoredAssistant(
            prefs.getString(KEY_STORED_ASSISTANT, null),
            prefs.getString(KEY_STORED_VOICE, null),
        )
    }

    fun clearStoredAssistant(context: Context) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
            .remove(KEY_STORED_VALID).remove(KEY_STORED_ASSISTANT).remove(KEY_STORED_VOICE)
            .apply()
    }
}
