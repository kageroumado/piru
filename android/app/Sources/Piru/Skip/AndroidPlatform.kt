// Device settings the Swift side reads from Java (Android/Platform/Locale+Android.swift): the
// time zone by its IANA identifier, the language list, the country, the 12/24-hour clock, and a
// listener for zone changes; which store installed the app (Android/Views/Support+Android.swift); and the
// name the device goes by (Android/Platform/DeviceName+Android.swift).
package piru.module

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import android.system.Os
import androidx.appcompat.app.AppCompatDelegate
import androidx.core.content.ContextCompat
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import skip.foundation.ProcessInfo

class AndroidPlatform {
    companion object {
        private var timeZoneReceiver: BroadcastReceiver? = null
        private val icuTimeZoneFiles = setOf(
            "zoneinfo64.res",
            "metaZones.res",
            "timezoneTypes.res",
            "windowsZones.res",
        )
        private val systemIcuTimeZonePaths = listOf(
            "/apex/com.android.tzdata/etc/icu/icu_tzdata.dat",
            "/data/misc/zoneinfo/current/icu/icu_tzdata.dat",
            "/system/usr/icu/icu_tzdata.dat",
        )

        /// Points Swift's bundled ICU at Android's live system tzdata before Foundation reads any
        /// time zone. Swift's static ICU carries a fixed tzdata snapshot (for example 2025b, prior
        /// to British Columbia's permanent daylight time), whereas Android updates `icu_tzdata.dat`
        /// through Play System Updates; extracting its four `.res` tables into `noBackupFilesDir`
        /// and setting `ICU_TIMEZONE_FILES_DIR` keeps Swift's `TimeZone` aligned with Android's
        /// `DatePicker` and system clock.
        @JvmStatic
        fun installSystemTimeZoneData(context: Context) {
            runCatching {
                val source = systemIcuTimeZonePaths
                    .map(::File)
                    .firstOrNull { it.isFile && it.canRead() && it.length() > 64 }
                    ?: return
                val outDir = File(context.noBackupFilesDir, "icu-tzdata")
                val stampFile = File(outDir, ".stamp")
                val expectedStamp = "${source.absolutePath}:${source.length()}:${source.lastModified()}"
                val zoneInfo = File(outDir, "zoneinfo64.res")
                if (!zoneInfo.isFile || zoneInfo.length() == 0L || runCatching { stampFile.readText() }.getOrNull() != expectedStamp) {
                    if (!outDir.exists() && !outDir.mkdirs()) return
                    if (!extractIcuTimeZoneResources(source, outDir)) return
                    stampFile.writeText(expectedStamp)
                }
                if (zoneInfo.isFile && zoneInfo.length() > 0L) {
                    Os.setenv("ICU_TIMEZONE_FILES_DIR", outDir.absolutePath, true)
                }
            }
        }

        private fun extractIcuTimeZoneResources(source: File, outDir: File): Boolean {
            val bytes = source.readBytes()
            if (bytes.size < 32) return false
            if ((bytes[2].toInt() and 0xFF) != 0xDA || (bytes[3].toInt() and 0xFF) != 0x27) return false
            if (bytes[8].toInt() != 0) return false
            if (bytes[12] != 'C'.code.toByte() || bytes[13] != 'm'.code.toByte() ||
                bytes[14] != 'n'.code.toByte() || bytes[15] != 'D'.code.toByte()
            ) {
                return false
            }

            val buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val toc = buf.getShort(0).toInt() and 0xFFFF
            if (toc + 4 > bytes.size) return false
            val count = buf.getInt(toc)
            if (count <= 0 || toc + 4 + count * 8 > bytes.size) return false

            val entries = ArrayList<Pair<String, Int>>(count)
            for (i in 0 until count) {
                val nameOff = buf.getInt(toc + 4 + i * 8)
                val dataOff = buf.getInt(toc + 4 + i * 8 + 4)
                val nameStart = toc + nameOff
                if (nameStart < toc || nameStart >= bytes.size || dataOff < 0 || toc + dataOff >= bytes.size) {
                    return false
                }
                var nameEnd = nameStart
                while (nameEnd < bytes.size && bytes[nameEnd].toInt() != 0) {
                    nameEnd++
                }
                val entryName = String(bytes, nameStart, nameEnd - nameStart, Charsets.US_ASCII)
                entries.add(entryName to dataOff)
            }

            val sortedOffsets = entries.map { it.second }.distinct().sorted()
            var wroteZoneInfo = false
            for ((entryName, dataOff) in entries) {
                val baseName = entryName.substringAfterLast('/')
                if (baseName !in icuTimeZoneFiles) continue
                val start = toc + dataOff
                val nextOff = sortedOffsets.firstOrNull { it > dataOff }
                val end = if (nextOff != null) toc + nextOff else bytes.size
                if (end - start < 16) continue
                if ((bytes[start + 2].toInt() and 0xFF) != 0xDA || (bytes[start + 3].toInt() and 0xFF) != 0x27) continue
                val target = File(outDir, baseName)
                val temp = File(outDir, "$baseName.tmp")
                temp.outputStream().use { it.write(bytes, start, end - start) }
                if (!temp.renameTo(target)) {
                    temp.copyTo(target, overwrite = true)
                    temp.delete()
                }
                if (baseName == "zoneinfo64.res") {
                    wroteZoneInfo = true
                }
            }
            return wroteZoneInfo
        }

        /// The zone's IANA identifier ("Asia/Shanghai").
        @JvmStatic
        fun timeZoneID(): String = java.util.TimeZone.getDefault().id

        /// The device's current UTC offset in seconds (including DST) as a decimal string,
        /// read from Android's own tzdata so Swift can verify its zone offset agrees.
        @JvmStatic
        fun timeZoneOffsetSeconds(): String =
            (java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000).toString()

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

        /// The name the user gave the device (Settings ▸ About phone ▸ Device name; Samsung keeps
        /// it in the system table), else `modelName()`. A name equal to `Build.MODEL` is the
        /// system's default rather than one the user gave, and the emulator's is its image id.
        @JvmStatic
        fun deviceName(): String {
            val resolver = ProcessInfo.processInfo.androidContext.contentResolver
            val given = listOf(
                { android.provider.Settings.Global.getString(resolver, "device_name") },
                { android.provider.Settings.System.getString(resolver, "device_name") },
            ).firstNotNullOfOrNull { read ->
                runCatching(read).getOrNull()?.trim()?.takeIf { it.isNotEmpty() && it != Build.MODEL }
            }
            return given ?: modelName()
        }

        /// The device as people know it: the maker and model ("Google Pixel 8", "Samsung
        /// SM-S918B"), or "Android Emulator" on an emulator image, whose model is an image id
        /// such as `sdk_gphone64_arm64`.
        private fun modelName(): String {
            if (Build.HARDWARE == "ranchu" || Build.HARDWARE == "goldfish" || Build.PRODUCT.startsWith("sdk_")) {
                return "Android Emulator"
            }
            val model = Build.MODEL.trim()
            val maker = Build.MANUFACTURER.trim().replaceFirstChar { it.titlecase() }
            return if (maker.isEmpty() || model.startsWith(maker, ignoreCase = true)) model else "$maker $model"
        }

        /// Whether this copy is Google Play's: built into the bundle Play distributes
        /// (package-bundle.sh), or installed by the Play Store. The build's own mark covers
        /// Google's review devices, which can install the bundle by another route. A failed
        /// lookup answers yes, the answer that hides donation links and the update check.
        @JvmStatic
        fun installedFromGooglePlay(): Boolean {
            val context = ProcessInfo.processInfo.androidContext
            val distribution = runCatching {
                context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
                    .metaData?.getString("glass.kagerou.piru.distribution")
            }.getOrElse { return true }
            if (distribution == "play") return true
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
