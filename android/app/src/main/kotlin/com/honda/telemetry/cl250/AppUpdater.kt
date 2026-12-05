package com.honda.telemetry.cl250

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File

/**
 * Native half of the in-app updater (D-153, PROVISIONAL). The APK comes from
 * our own vehicle-server (downloaded and verified in Dart); this object only
 * reads the installed versionCode, checks and requests the "install unknown
 * apps" permission for this app and hands the file to [PackageInstaller].
 * Android always asks the user to confirm a non-Play install; nothing here
 * installs silently.
 *
 * Nothing throws: every call returns a value, failures come back as
 * `ok = false` with a short `error`.
 */
object AppUpdater {
    const val ACTION_STATUS = "dev.kanthaka.app.APP_UPDATE_STATUS"

    /** Receives the installer's final status (set by [MainActivity]); may be null. */
    @Volatile
    var statusListener: ((Map<String, Any?>) -> Unit)? = null

    /** The installed versionCode, or -1 when it cannot be read. */
    fun versionCode(context: Context): Long =
        try {
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
        } catch (e: Exception) {
            -1L
        }

    /** The installed versionName (e.g. 0.6.0), or null when it cannot be read. */
    fun versionName(context: Context): String? =
        try {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        } catch (e: Exception) {
            null
        }

    /** True when this app may install packages (Android 8+: per-app switch). */
    fun canInstall(context: Context): Boolean =
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.packageManager.canRequestPackageInstalls()
            } else {
                true
            }
        } catch (e: Exception) {
            false
        }

    /** Opens the system page where the user allows installs from this app. */
    fun openInstallSettings(context: Context): Boolean =
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + context.packageName)
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }

    /**
     * Copies [path] into a [PackageInstaller] session and commits it. The
     * system then asks the user to confirm ([AppUpdateReceiver] starts that
     * dialog). Returns `ok = true` once the session is committed; the final
     * result arrives through [statusListener].
     */
    fun install(context: Context, path: String?): Map<String, Any?> {
        if (path.isNullOrBlank()) return failure("no file path")
        val file = File(path)
        if (!file.isFile) return failure("file not found")
        if (!canInstall(context)) return failure("install permission missing")
        var session: PackageInstaller.Session? = null
        var sessionId = -1
        val installer = context.packageManager.packageInstaller
        return try {
            val params = PackageInstaller.SessionParams(
                PackageInstaller.SessionParams.MODE_FULL_INSTALL
            )
            params.setAppPackageName(context.packageName)
            params.setSize(file.length())
            sessionId = installer.createSession(params)
            val opened = installer.openSession(sessionId)
            session = opened
            file.inputStream().use { input ->
                opened.openWrite("update.apk", 0, file.length()).use { out ->
                    input.copyTo(out)
                    opened.fsync(out)
                }
            }
            val intent = Intent(context, AppUpdateReceiver::class.java)
                .setAction(ACTION_STATUS)
                .setPackage(context.packageName)
            // The system fills in the status extras, so the intent is mutable.
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
            val pending = PendingIntent.getBroadcast(context, sessionId, intent, flags)
            opened.commit(pending.intentSender)
            opened.close()
            session = null
            mapOf("ok" to true, "error" to null)
        } catch (e: Exception) {
            try {
                session?.abandon()
            } catch (_: Exception) {
            }
            failure(e.javaClass.simpleName + ": " + (e.message ?: "install failed"))
        }
    }

    private fun failure(error: String): Map<String, Any?> = mapOf("ok" to false, "error" to error)
}
