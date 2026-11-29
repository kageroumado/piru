// App Lock's two platform pieces on Android, both through Skip/AndroidPrivacy.kt: the
// biometric key (LocalAuthentication and a biometry-bound Keychain item on iOS) and the
// recent-apps card (the app-switcher blur on iOS).

import Foundation
import SkipBridge
import Synchronization

/// Calls into Skip/AndroidPrivacy.kt.
nonisolated enum AndroidPrivacy {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidPrivacy")
    }

    static func setHidesRecents(_ hides: Bool, blockingScreenshots: Bool) {
        _ = try? kotlin?.setHidesRecents(hides, blockingScreenshots) as Void?
    }

    /// Whether hiding Piru in recent apps also blocks screenshots, as it does before Android 13.
    static var hidingRecentsBlocksScreenshots: Bool {
        (try? kotlin?.hidingRecentsBlocksScreenshots() as Bool?) == true
    }

    static func copySecret(_ text: String) {
        _ = try? kotlin?.copySecret(text) as Void?
    }

    static func biometricsAvailable() -> Bool {
        (try? kotlin?.biometricsAvailable() as Bool?) == true
    }

    static func enroll(_ alias: String) -> Bool {
        (try? kotlin?.enroll(alias) as Bool?) == true
    }

    static func unenroll(_ alias: String) {
        _ = try? kotlin?.unenroll(alias) as Void?
    }

    static func authenticate(alias: String, title: String, cancel: String, request: Int) {
        _ = try? kotlin?.authenticate(alias, title, cancel, request) as Void?
    }
}

/// Receives a biometric prompt's outcome from Kotlin and hands it to whoever asked.
/* SKIP @bridge */ public final class AndroidBiometricResults: @unchecked Sendable {
    /* SKIP @bridge */ public static let shared = AndroidBiometricResults()

    private struct State {
        var lastRequest = 0
        var waiting: [Int: CheckedContinuation<Int, Never>] = [:]
    }

    private let state = Mutex(State())

    private init() {}

    /* SKIP @bridge */ public func finished(_ request: Int, _ outcome: Int) {
        let continuation = state.withLock { $0.waiting.removeValue(forKey: request) }
        continuation?.resume(returning: outcome)
    }

    /// Starts a prompt through `start`, which is given the request's number, and returns
    /// what Kotlin reports for it.
    func outcome(of start: (_ request: Int) -> Void) async -> Int {
        await withCheckedContinuation { continuation in
            let request = state.withLock { state in
                state.lastRequest += 1
                state.waiting[state.lastRequest] = continuation
                return state.lastRequest
            }
            start(request)
        }
    }
}

/// Opens Piru with the phone's fingerprint or face. The key behind it is the Android
/// Keystore's, usable only after a strong biometric match and gone once a finger or face is
/// added, which is what `.biometryCurrentSet` gives the iOS build. The phone's PIN or pattern
/// never opens it.
nonisolated struct AndroidBiometricUnlock: BiometricUnlocking {
    /// The Keystore alias of this journal's key.
    let alias: String

    func available() -> BiometryKind? {
        AndroidPrivacy.biometricsAvailable() ? .deviceBiometrics : nil
    }

    func enroll() throws {
        guard AndroidPrivacy.enroll(alias) else { throw SecretStorageError.failure(errSecParam) }
    }

    func unenroll() {
        AndroidPrivacy.unenroll(alias)
    }

    func authenticate(reason: String) async -> BiometricOutcome {
        let cancel = String(localized: "Cancel")
        let outcome = await AndroidBiometricResults.shared.outcome { request in
            AndroidPrivacy.authenticate(alias: alias, title: reason, cancel: cancel, request: request)
        }
        // The numbers AndroidPrivacy.kt reports.
        switch outcome {
        case 0: return .unlocked
        case 2: return .invalidated
        default: return .declined
        }
    }
}

/// Keeps the recent-apps card in line with Blur in App Switcher. Before Android 13 hiding
/// the card also blocks screenshots, which only someone who locks Piru is asked to accept.
@MainActor
enum AndroidRecentsCard {
    static func install() {
        PrivacyStore.shared.switcherBlurChanged = { apply() }
        AppLockStore.shared.listen { event in
            if event == .enabledChanged { apply() }
        }
        apply()
    }

    private static func apply() {
        AndroidPrivacy.setHidesRecents(
            PrivacyStore.shared.blursAppSwitcher, blockingScreenshots: AppLockStore.shared.isEnabled,
        )
    }
}
