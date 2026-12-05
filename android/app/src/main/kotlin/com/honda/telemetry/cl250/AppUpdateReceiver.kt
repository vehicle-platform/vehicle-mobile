package com.honda.telemetry.cl250

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build

/**
 * Receives the [PackageInstaller] session status of the in-app update (D-153).
 * On `STATUS_PENDING_USER_ACTION` it starts the system confirmation dialog
 * (Android always asks for a non-Play install); every other status is passed on
 * to Dart through [AppUpdater.statusListener]. Not exported.
 */
class AppUpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            try {
                val confirm: Intent? =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(Intent.EXTRA_INTENT)
                    }
                if (confirm != null) {
                    confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(confirm)
                }
            } catch (e: Exception) {
                report(status, "could not open the confirmation: " + (e.message ?: ""))
                return
            }
        }
        report(status, message)
    }

    private fun report(status: Int, message: String?) {
        try {
            AppUpdater.statusListener?.invoke(
                mapOf("status" to status, "message" to message, "pending" to (status == PackageInstaller.STATUS_PENDING_USER_ACTION))
            )
        } catch (_: Exception) {
        }
    }
}
