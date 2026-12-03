package com.honda.telemetry.cl250

import android.content.Intent
import android.speech.RecognitionService
import android.speech.SpeechRecognizer

/**
 * Stub required by the voice-interaction metadata: Android only lists a
 * digital assistant that declares a recognition service. It never recognises
 * anything (speech-to-text stays with the phone's own recogniser through the
 * speech_to_text plugin) and reports a client error to any caller.
 */
class AssistantRecognitionService : RecognitionService() {
    override fun onStartListening(recognizerIntent: Intent?, listener: RecognitionService.Callback?) {
        try {
            listener?.error(SpeechRecognizer.ERROR_CLIENT)
        } catch (e: Exception) {
            // Caller already gone.
        }
    }

    override fun onCancel(listener: RecognitionService.Callback?) {}

    override fun onStopListening(listener: RecognitionService.Callback?) {}
}
