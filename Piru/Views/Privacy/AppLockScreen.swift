import SwiftUI

/// The screen App Lock puts over Piru, laid out as the iPhone Lock Screen's
/// passcode entry: light text and glass keys over Piru dimmed and blurred, the
/// way the Lock Screen dims the wallpaper. Face ID sits under the pad's left
/// column, where the Lock Screen keeps Emergency.
///
/// It looks and answers the same whichever journal is showing and whichever
/// code is typed.
struct AppLockScreen: View {
    /// The scene is frontmost, so a Face ID prompt can come up.
    let isActive: Bool

    @State private var lock = AppLockStore.shared

    var body: some View {
        PasscodePad(
            title: Text("Enter Piru Passcode"),
            message: lock.retryAfter.map(Self.delayMessage),
            isDisabled: lock.retryAfter != nil,
            leadingAction: biometricAction,
        ) { code in
            await lock.submit(code) == .accepted
        }
        .padding(.horizontal, Spacing.xxxl)
        .padding(.top, Spacing.xxxl)
        .padding(.bottom, Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LockBackdrop() }
        .environment(\.colorScheme, .dark)
        .task(id: startsBiometrics) {
            if startsBiometrics {
                await lock.unlockWithBiometrics()
            }
        }
        .task(id: lock.retryAfter) {
            guard let until = lock.retryAfter else { return }
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow) + 0.5))
            lock.refreshDelay()
        }
    }

    private var biometricAction: PasscodePad.Action? {
        guard lock.offersBiometrics, let biometry = lock.biometry else { return nil }
        return PasscodePad.Action(
            label: biometry.name,
            accessibilityLabel: biometry.useLabel,
            isEnabled: !lock.isAuthenticating,
        ) {
            Task(name: "Unlock with biometrics") { await lock.unlockWithBiometrics() }
        }
    }

    private var startsBiometrics: Bool {
        isActive && lock.isLocked && lock.startsBiometrics && lock.offersBiometrics
    }

    private static func delayMessage(_ until: Date) -> Text {
        Text("Try again at \(until, format: .dateTime.hour().minute())")
    }
}

/// What the lock screen sits on: Piru underneath, blurred past reading and
/// dimmed, as the Lock Screen treats its wallpaper.
private struct LockBackdrop: View {
    /// The dimming Apple gives bright content under glass.
    private static let dimming = 0.35

    var body: some View {
        #if os(Android)
            // Compose draws a material as a translucent fill with no blur, so
            // the journal would show through it: the backdrop stays opaque.
            Theme.background.ignoresSafeArea()
        #else
            Rectangle()
                .fill(.thickMaterial)
                .overlay(Color.black.opacity(Self.dimming))
                .ignoresSafeArea()
        #endif
    }
}

extension BiometryKind {
    /// The sensor's name, as the Privacy page's row.
    var name: Text {
        switch self {
        case .faceID: Text("Face ID")
        case .touchID: Text("Touch ID")
        case .opticID: Text("Optic ID")
        case .deviceBiometrics: Text("Fingerprint or Face")
        }
    }

    /// The lock screen's button.
    var useLabel: Text {
        switch self {
        case .faceID: Text("Use Face ID")
        case .touchID: Text("Use Touch ID")
        case .opticID: Text("Use Optic ID")
        case .deviceBiometrics: Text("Use Fingerprint or Face")
        }
    }

    var symbol: String {
        switch self {
        case .faceID: "faceid"
        case .touchID, .deviceBiometrics: "touchid"
        case .opticID: "opticid"
        }
    }
}
