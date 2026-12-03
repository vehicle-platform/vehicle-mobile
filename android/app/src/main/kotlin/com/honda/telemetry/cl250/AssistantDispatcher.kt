package com.honda.telemetry.cl250

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager

/**
 * Decides where an assistant invocation goes (D-148): our voice assistant
 * while the bike is live, the phone's standard assistant otherwise. The
 * decision reads one preference value and never blocks; whatever goes wrong,
 * the answer is [Route.FORWARD].
 */
object AssistantDispatcher {
    enum class Route { OPEN_OURS, FORWARD }

    /** Assist action strings of the platform assistants. */
    private const val ACTION_VOICE_ASSIST = "android.intent.action.VOICE_ASSIST"

    /** Last resort when no previous assistant is known: the Google app. */
    private const val GOOGLE_APP = "com.google.android.googlequicksearchbox"

    fun decide(context: Context): Route =
        try {
            if (DispatchPrefs.isBikeLive(context)) Route.OPEN_OURS else Route.FORWARD
        } catch (e: Throwable) {
            Route.FORWARD
        }

    /** Opens our assistant screen: the existing voice-command path of the activity. */
    fun ownIntent(context: Context): Intent =
        Intent(Intent.ACTION_VOICE_COMMAND)
            .setClassName(context, MainActivity::class.java.name)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    /**
     * Intents that may reach the standard assistant, best first. Every one
     * names a package other than our own, so a forward can never loop back
     * into this app.
     */
    fun forwardCandidates(context: Context): List<Intent> {
        val own = context.packageName
        val packages = LinkedHashSet<String>()
        DispatchPrefs.previousAssistant(context)?.packageName?.let { packages.add(it) }
        packages.add(GOOGLE_APP)
        val intents = ArrayList<Intent>()
        for (pkg in packages) {
            if (pkg == own) continue
            for (action in listOf(Intent.ACTION_ASSIST, Intent.ACTION_VOICE_COMMAND, ACTION_VOICE_ASSIST)) {
                intents.add(Intent(action).setPackage(pkg))
            }
        }
        // Any other app that handles the voice-command intent.
        try {
            val pm = context.packageManager
            val others = pm.queryIntentActivities(Intent(Intent.ACTION_VOICE_COMMAND), 0)
            for (info in others) {
                val pkg = info.activityInfo?.packageName ?: continue
                if (pkg == own) continue
                intents.add(
                    Intent(Intent.ACTION_VOICE_COMMAND)
                        .setClassName(pkg, info.activityInfo.name)
                )
            }
        } catch (e: Exception) {
            // Package visibility or a dead package manager: the fixed list stands.
        }
        return intents.map { it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
    }

    /**
     * Launches the first candidate that resolves to something that is not this
     * app. [launch] starts an activity (the session's startAssistantActivity
     * or Context.startActivity). Returns what was launched, or null.
     */
    fun forward(context: Context, launch: (Intent) -> Unit): Intent? {
        val own = context.packageName
        for (intent in forwardCandidates(context)) {
            val target = try {
                context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                    ?: context.packageManager.resolveActivity(intent, 0)
            } catch (e: Exception) {
                null
            }
            // Unresolvable (or invisible) candidates are still tried below
            // when visibility hides them; only a resolve to ourselves is
            // skipped.
            if (target?.activityInfo?.packageName == own) continue
            try {
                launch(intent)
                return intent
            } catch (e: ActivityNotFoundException) {
                continue
            } catch (e: SecurityException) {
                continue
            }
        }
        return null
    }
}
