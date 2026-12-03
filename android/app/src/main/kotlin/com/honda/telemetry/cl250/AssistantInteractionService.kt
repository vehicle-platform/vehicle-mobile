package com.honda.telemetry.cl250

import android.service.voice.VoiceInteractionService

/**
 * Makes the app selectable as the phone's default digital assistant (D-148
 * item 1). The service does no work of its own: the system binds it, and every
 * assistant invocation (intercom button, headset key, long press) opens an
 * [AssistantSession] through [AssistantSessionService].
 */
class AssistantInteractionService : VoiceInteractionService()
