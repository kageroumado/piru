import SwiftUI

/// The screen App Lock puts over Piru: the passcode pad, and Face ID under it.
///
/// It looks and answers the same whichever journal is showing and whichever
/// code is typed.
struct AppLockScreen: View {
    /// The scene is frontmost, so a Face ID prompt can come up.
    let isActive: Bool

    @State private var lock = AppLockStore.shared

    var body: some View {
        VStack(spacing: Spacing.xxxl) {
            Spacer(minLength: Spacing.xxl)
            Image("AppIconArtwork")
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            PasscodePad(
                title: Text("Enter Piru Passcode"),
                message: lock.retryAfter.map(Self.delayMessage),
                isDisabled: lock.retryAfter != nil,
            ) { code in
                await lock.submit(code) == .accepted
            }
            Spacer(minLength: Spacing.md)
            Button {
                Task(name: "Unlock with biometrics") { await lock.unlockWithBiometrics() }
            } label: {
                (lock.biometry?.useLabel ?? Text(verbatim: " "))
                    .padding(.horizontal, Spacing.xxl)
                    .padding(.vertical, Spacing.xl)
            }
            .disabled(!lock.offersBiometrics || lock.isAuthenticating)
            .opacity(lock.offersBiometrics ? 1 : 0)
            .accessibilityHidden(!lock.offersBiometrics)
        }
        .padding(Spacing.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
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

    private var startsBiometrics: Bool {
        isActive && lock.isLocked && lock.startsBiometrics && lock.offersBiometrics
    }

    private static func delayMessage(_ until: Date) -> Text {
        Text("Try again at \(until, format: .dateTime.hour().minute())")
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

    /// What the sensor opens while the decoy journal can show.
    var opensShowingJournal: Text {
        switch self {
        case .faceID: Text("Face ID opens whichever journal is showing.")
        case .touchID: Text("Touch ID opens whichever journal is showing.")
        case .opticID: Text("Optic ID opens whichever journal is showing.")
        case .deviceBiometrics: Text("Your fingerprint or face opens whichever journal is showing.")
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
