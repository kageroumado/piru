// Device settings the Swift side reads from Java (Android/Platform/Locale+Android.swift): the
// time zone by its IANA identifier, the language list, the country, the 12/24-hour clock, and a
// listener for zone changes; which store installed the app (Android/Views/Support+Android.swift); and the
// name the device goes by (Android/Platform/DeviceName+Android.swift).
package piru.module

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import androidx.appcompat.app.AppCompatDelegate
import androidx.core.content.ContextCompat
import skip.foundation.ProcessInfo

class AndroidPlatform {
    companion object {
        private var timeZoneReceiver: BroadcastReceiver? = null

        /// The zone's IANA identifier ("Asia/Shanghai").
        @JvmStatic
        fun timeZoneID(): String = java.util.TimeZone.getDefault().id

        /// Whether the device shows a 24-hour clock (Settings ▸ System ▸ Date & time).
        @JvmStatic
        fun uses24HourClock(): Boolean =
            android.text.format.DateFormat.is24HourFormat(ProcessInfo.processInfo.androidContext)

        /// The user's languages in order, as BCP 47 tags joined by commas: the per-app
        /// language when one is set, else the device list.
        @JvmStatic
        fun languageTags(): String {
            val app = AppCompatDelegate.getApplicationLocales()
            return if (!app.isEmpty) app.toLanguageTags() else LocaleList.getAdjustedDefault().toLanguageTags()
        }

        /// The country of the device's first language that names one ("US"), empty when none does.
        /// Read from the system's list: a per-app language often carries no country.
        @JvmStatic
        fun regionCode(): String {
            val locales = Resources.getSystem().configuration.locales
            return (0 until locales.size()).map { locales[it].country }.firstOrNull { it.isNotEmpty() } ?: ""
        }

        /// The name the user gave the device (Settings ▸ About phone ▸ Device name), else the
        /// manufacturer's model name.
        @JvmStatic
        fun deviceName(): String {
            val context = ProcessInfo.processInfo.androidContext
            val named = runCatching { android.provider.Settings.Global.getString(context.contentResolver, "device_name") }.getOrNull()
            return if (!named.isNullOrBlank()) named else Build.MODEL
        }

        /// Whether the Play Store installed this copy. A failed lookup answers yes, the answer
        /// that hides donation links.
        @JvmStatic
        fun installedFromGooglePlay(): Boolean {
            val context = ProcessInfo.processInfo.androidContext
            val installer = runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    context.packageManager.getInstallSourceInfo(context.packageName).installingPackageName
                } else {
                    @Suppress("DEPRECATION")
                    context.packageManager.getInstallerPackageName(context.packageName)
                }
            }.getOrElse { return true }
            return installer == "com.android.vending"
        }

        /// Tells the app delegate whenever the device's time zone changes.
        @JvmStatic
        fun watchTimeZone(context: Context) {
            if (timeZoneReceiver != null) return
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) {
                    PiruAppDelegate.shared.onTimeZoneChanged(timeZoneID())
                }
            }
            ContextCompat.registerReceiver(
                context,
                receiver,
                IntentFilter(Intent.ACTION_TIMEZONE_CHANGED),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            timeZoneReceiver = receiver
        }
    }
}
