package com.honda.telemetry.cl250

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.provider.Settings

/**
 * Switches the phone's default digital assistant to this app while the bike is
 * live and back afterwards (D-148 amendment, PROVISIONAL). It writes the two
 * `Settings.Secure` values that name the assistant, which needs
 * `WRITE_SECURE_SETTINGS`; a normal app cannot hold it, it is granted once
 * over adb (`tool/grant-assistant-switch.sh`). The `android.app.role.ASSISTANT`
 * role holder is not changed.
 *
 * Nothing here throws: every call returns a [Result]. The dispatcher
 * ([AssistantDispatcher]) stays the safety net, so a failed or skipped switch
 * never leaves the phone without a working assistant.
 */
object AssistantSwitcher {
    data class Result(val ok: Boolean, val changed: Boolean, val error: String? = null) {
        fun toMap(): Map<String, Any?> = mapOf("ok" to ok, "changed" to changed, "error" to error)
    }

    /** True when `WRITE_SECURE_SETTINGS` has been granted to this app. */
    fun available(context: Context): Boolean =
        try {
            context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) ==
                PackageManager.PERMISSION_GRANTED
        } catch (e: Exception) {
            false
        }

    fun ourComponent(context: Context): ComponentName =
        ComponentName(context, AssistantInteractionService::class.java)

    private fun read(context: Context, key: String): String? =
        try {
            Settings.Secure.getString(context.contentResolver, key)?.takeIf { it.isNotBlank() }
        } catch (e: Exception) {
            null
        }

    private fun isOurs(context: Context, flat: String?): Boolean {
        if (flat.isNullOrBlank()) return false
        val component = ComponentName.unflattenFromString(flat) ?: return false
        return component == ourComponent(context)
    }

    private fun installed(context: Context, flat: String?): Boolean {
        val pkg = flat?.let { ComponentName.unflattenFromString(it)?.packageName } ?: return false
        return try {
            context.packageManager.getPackageInfo(pkg, 0)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun write(context: Context, key: String, value: String?) {
        if (!Settings.Secure.putString(context.contentResolver, key, value)) {
            throw IllegalStateException("could not write $key")
        }
    }

    /** Makes this app the selected assistant, remembering the previous selection. */
    fun switchToUs(context: Context): Result {
        if (!available(context)) return Result(false, false, "WRITE_SECURE_SETTINGS is not granted")
        return try {
            val assistant = read(context, DispatchPrefs.SETTING_ASSISTANT)
            val voice = read(context, DispatchPrefs.SETTING_VOICE)
            if (isOurs(context, assistant)) return Result(true, false)
            // The dispatcher forwards to this one if the stored values are lost.
            DispatchPrefs.rememberPreviousAssistant(context)
            DispatchPrefs.storeAssistant(
                context,
                assistant,
                voice?.takeUnless { isOurs(context, it) },
            )
            val ours = ourComponent(context).flattenToString()
            try {
                write(context, DispatchPrefs.SETTING_ASSISTANT, ours)
                write(context, DispatchPrefs.SETTING_VOICE, ours)
            } catch (e: Exception) {
                // Half-written: put back what was there, best effort.
                try {
                    write(context, DispatchPrefs.SETTING_ASSISTANT, assistant)
                    write(context, DispatchPrefs.SETTING_VOICE, voice)
                    DispatchPrefs.clearStoredAssistant(context)
                } catch (ignored: Exception) {
                }
                throw e
            }
            Result(true, true)
        } catch (e: SecurityException) {
            Result(false, false, "SecurityException: ${e.message}")
        } catch (e: Exception) {
            Result(false, false, "${e.javaClass.simpleName}: ${e.message}")
        }
    }

    /**
     * Gives the stored assistant back, but only while this app is still the
     * selected one. Nothing stored: nothing changes. A stored assistant whose
     * package is gone falls back to the dispatcher's previous assistant, then
     * to doing nothing, so the phone never ends up without an assistant.
     */
    fun restore(context: Context): Result {
        if (!available(context)) return Result(false, false, "WRITE_SECURE_SETTINGS is not granted")
        return try {
            val stored = DispatchPrefs.storedAssistant(context) ?: return Result(true, false)
            if (!isOurs(context, read(context, DispatchPrefs.SETTING_ASSISTANT))) {
                // The user chose something else meanwhile; do not overwrite it.
                DispatchPrefs.clearStoredAssistant(context)
                return Result(true, false)
            }
            val previous = DispatchPrefs.previousAssistant(context)?.flattenToString()
            val assistant: String? = when {
                stored.assistant == null -> null
                installed(context, stored.assistant) -> stored.assistant
                installed(context, previous) -> previous
                else -> return Result(false, false, "previous assistant is not installed")
            }
            val voice: String? = when {
                stored.voice == null -> null
                installed(context, stored.voice) -> stored.voice
                else -> assistant
            }
            write(context, DispatchPrefs.SETTING_ASSISTANT, assistant)
            write(context, DispatchPrefs.SETTING_VOICE, voice)
            DispatchPrefs.clearStoredAssistant(context)
            Result(true, true)
        } catch (e: SecurityException) {
            Result(false, false, "SecurityException: ${e.message}")
        } catch (e: Exception) {
            Result(false, false, "${e.javaClass.simpleName}: ${e.message}")
        }
    }

    fun status(context: Context): Map<String, Any?> {
        val stored = try {
            DispatchPrefs.storedAssistant(context)
        } catch (e: Exception) {
            null
        }
        val current = read(context, DispatchPrefs.SETTING_ASSISTANT)
        return mapOf(
            "available" to available(context),
            "current" to current,
            "stored" to stored?.assistant,
            "hasStored" to (stored != null),
            "ours" to isOurs(context, current),
            "package" to context.packageName,
        )
    }
}
