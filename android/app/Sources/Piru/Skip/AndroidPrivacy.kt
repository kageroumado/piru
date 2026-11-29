// The Android side of App Lock (Android/Platform/Privacy+Android.swift): opening Piru with
// a fingerprint or a face, and keeping Piru's screen out of the recent-apps card.
//
// Biometrics are bound to a key, the way the iOS build binds them to a Keychain item. Each
// journal has an EC signing key in the Android Keystore that can be used only right after a
// strong biometric match and is destroyed when a fingerprint or face is added. Opening Piru
// is signing a fresh challenge with that key inside the prompt and verifying the signature,
// so there is no yes-or-no answer for a patched process to flip, and the device's PIN or
// pattern never stands in for the finger. The outcome goes back to Swift through the bridged
// AndroidBiometricResults.
package piru.module

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.view.WindowManager
import androidx.appcompat.app.AppCompatActivity
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import java.lang.ref.WeakReference
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.ECGenParameterSpec

class AndroidPrivacy {
    companion object {
        /// The outcomes `authenticate` reports, matching BiometricOutcome's order in Swift.
        private const val UNLOCKED = 0
        private const val DECLINED = 1
        private const val INVALIDATED = 2

        private var activity: WeakReference<AppCompatActivity>? = null
        private var hidesRecents = false
        private var mayBlockScreenshots = false

        /// Remembers the activity the prompt is shown from, and gives its window the choice
        /// already made: Android recreates the activity, and a new window starts without it.
        @JvmStatic
        fun register(activity: AppCompatActivity) {
            this.activity = WeakReference(activity)
            applyRecents(activity)
        }

        // Recent apps

        /// Keeps Piru's screen out of the recent-apps card, or lets it back in.
        ///
        /// Android 13 and later can leave the card blank and nothing else. Before that the
        /// only tool is FLAG_SECURE, which also blocks screenshots and screen recording, so it
        /// is used only when `blockingScreenshots` allows that price.
        @JvmStatic
        fun setHidesRecents(hides: Boolean, blockingScreenshots: Boolean) {
            hidesRecents = hides
            mayBlockScreenshots = blockingScreenshots
            val activity = activity?.get() ?: return
            activity.runOnUiThread { applyRecents(activity) }
        }

        /// Whether leaving the card blank costs screenshots on this version of Android.
        @JvmStatic
        fun hidingRecentsBlocksScreenshots(): Boolean = Build.VERSION.SDK_INT < 33

        private fun applyRecents(activity: AppCompatActivity) {
            if (Build.VERSION.SDK_INT >= 33) {
                activity.setRecentsScreenshotEnabled(!hidesRecents)
            } else if (hidesRecents && mayBlockScreenshots) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        }

        // The clipboard

        /// Copies `text` as sensitive, so Android 13 and later show no preview of it, and
        /// clears the clipboard two minutes later if it still holds this copy.
        @JvmStatic
        fun copySecret(text: String) {
            val activity = activity?.get() ?: return
            activity.runOnUiThread {
                val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                val clip = ClipData.newPlainText("Piru", text)
                clip.description.extras = PersistableBundle().apply {
                    putBoolean(if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE", true)
                }
                clipboard.setPrimaryClip(clip)
                Handler(Looper.getMainLooper()).postDelayed({
                    if (clipboard.primaryClip?.getItemAt(0)?.text?.toString() == text) {
                        if (Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
                    }
                }, 120_000)
            }
        }

        // Biometrics

        /// Whether a strong biometric (class 3) is enrolled and usable now.
        @JvmStatic
        fun biometricsAvailable(): Boolean {
            val activity = activity?.get() ?: return false
            return BiometricManager.from(activity)
                .canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
        }

        /// Makes the key the currently enrolled fingerprints and faces open, replacing any
        /// older one. False when the Keystore refuses, as it does with nothing enrolled.
        @JvmStatic
        fun enroll(alias: String): Boolean = try {
            val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) {
                spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            } else {
                @Suppress("DEPRECATION")
                spec.setUserAuthenticationValidityDurationSeconds(-1)
            }
            val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
            generator.initialize(spec.build())
            generator.generateKeyPair()
            true
        } catch (error: Exception) {
            android.util.Log.e("Piru", "biometric key not made", error)
            false
        }

        @JvmStatic
        fun unenroll(alias: String) {
            try {
                KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias)
            } catch (error: Exception) {
                android.util.Log.e("Piru", "biometric key not removed", error)
            }
        }

        /// Shows the biometric prompt for the key `alias` and reports the outcome to
        /// AndroidBiometricResults under `request`.
        @JvmStatic
        fun authenticate(alias: String, title: String, cancel: String, request: Int) {
            val activity = activity?.get()
            if (activity == null) {
                AndroidBiometricResults.shared.finished(request, DECLINED)
                return
            }
            activity.runOnUiThread { prompt(activity, alias, title, cancel, request) }
        }

        private fun prompt(activity: AppCompatActivity, alias: String, title: String, cancel: String, request: Int) {
            val results = AndroidBiometricResults.shared
            // Piru locks as it leaves the screen, and the lock screen asks at once. A prompt
            // asked for then is refused without a callback, so it waits for Piru to come
            // back, and an activity that goes away first answers no.
            val lifecycle = activity.lifecycle
            if (!lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                lifecycle.addObserver(object : DefaultLifecycleObserver {
                    override fun onResume(owner: LifecycleOwner) {
                        lifecycle.removeObserver(this)
                        prompt(activity, alias, title, cancel, request)
                    }

                    override fun onDestroy(owner: LifecycleOwner) {
                        lifecycle.removeObserver(this)
                        results.finished(request, DECLINED)
                    }
                })
                return
            }
            val store: KeyStore
            val signature: Signature
            try {
                store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                val key = store.getKey(alias, null) as? PrivateKey
                if (key == null) {
                    results.finished(request, INVALIDATED)
                    return
                }
                signature = Signature.getInstance("SHA256withECDSA")
                signature.initSign(key)
            } catch (error: KeyPermanentlyInvalidatedException) {
                // A fingerprint or face was added since the key was made.
                unenroll(alias)
                results.finished(request, INVALIDATED)
                return
            } catch (error: Exception) {
                android.util.Log.e("Piru", "biometric key not usable", error)
                results.finished(request, DECLINED)
                return
            }
            val challenge = ByteArray(32).also { SecureRandom().nextBytes(it) }
            val callback = object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    val verified = try {
                        val signer = result.cryptoObject?.signature ?: throw IllegalStateException("no signature")
                        signer.update(challenge)
                        val signed = signer.sign()
                        val verifier = Signature.getInstance("SHA256withECDSA")
                        verifier.initVerify(store.getCertificate(alias).publicKey)
                        verifier.update(challenge)
                        verifier.verify(signed)
                    } catch (error: Exception) {
                        android.util.Log.e("Piru", "biometric signature failed", error)
                        false
                    }
                    results.finished(request, if (verified) UNLOCKED else DECLINED)
                }

                // The prompt closed without a match: cancelled, timed out or locked out. A
                // finger that did not match keeps the prompt open and reports nothing here.
                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    results.finished(request, DECLINED)
                }
            }
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setNegativeButtonText(cancel)
                .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                .setConfirmationRequired(false)
                .build()
            try {
                BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback)
                    .authenticate(info, BiometricPrompt.CryptoObject(signature))
            } catch (error: Exception) {
                android.util.Log.e("Piru", "biometric prompt not shown", error)
                results.finished(request, DECLINED)
            }
        }
    }
}
