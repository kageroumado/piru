// Device settings the Swift side reads from Java (Android/Platform/Locale+Android.swift): the
// time zone by its IANA identifier, the language list, the 12/24-hour clock, and a listener for
// zone changes; and which store installed the app (Android/Views/Support+Android.swift).
package piru.module

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import android.text.format.DateFormat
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

        @JvmStatic
        fun uses24HourClock(): Boolean {
            val context = ProcessInfo.processInfo.androidContext
            val configuration = Configuration(context.resources.configuration)
            configuration.setLocales(Resources.getSystem().configuration.locales)
            return DateFormat.is24HourFormat(context.createConfigurationContext(configuration))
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
