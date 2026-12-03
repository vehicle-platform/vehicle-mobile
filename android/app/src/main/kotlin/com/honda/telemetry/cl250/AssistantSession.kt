package com.honda.telemetry.cl250

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionSession
import android.view.View

/**
 * One assistant invocation (D-148). Shows no window: it reads the bike-live
 * flag, starts the target and finishes at once.
 *
 * Bike live -> our voice assistant screen. Not live, or undecidable -> the
 * phone's standard assistant (never this app again).
 */
class AssistantSession(context: Context) : VoiceInteractionSession(context) {
    override fun onCreateContentView(): View? = null

    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        val ctx = context
        val route = AssistantDispatcher.decide(ctx)
        ButtonDiagnostics.emit(
            "intent",
            "VoiceInteractionSession.onShow showFlags=$showFlags route=$route"
        )
        when (route) {
            AssistantDispatcher.Route.OPEN_OURS -> launch(AssistantDispatcher.ownIntent(ctx))
            AssistantDispatcher.Route.FORWARD -> {
                val sent = AssistantDispatcher.forward(ctx) { launch(it) }
                ButtonDiagnostics.emit(
                    "intent",
                    "forward target=" + (sent?.let { it.`package` ?: it.component?.packageName ?: it.action } ?: "none")
                )
            }
        }
        finish()
    }

    /** startAssistantActivity is exempt from background-start limits; plain start is the fallback. */
    private fun launch(intent: Intent) {
        try {
            startAssistantActivity(intent)
        } catch (e: Exception) {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}
