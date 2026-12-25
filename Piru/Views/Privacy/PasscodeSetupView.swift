import SwiftUI

/// The sheet that asks for a passcode: the current one before a change, then
/// a new one typed twice.
struct PasscodeSetupView: View {
    enum Purpose: String, Identifiable {
        /// A first passcode: App Lock turns on.
        case turnOn
        /// The current passcode, then a new one.
        case change
        /// The current passcode: App Lock turns off.
        case turnOff
        /// A passcode for the decoy journal.
        case decoy
        /// The current passcode, before something only its holder may see
        /// or change.
        case confirm

        var id: String {
            rawValue
        }
    }

    private enum Step {
        case current
        case new
        case again
    }

    let purpose: Purpose
    /// Stores the new passcode, or acts on the confirmed current one. Throwing
    /// keeps the sheet up with the reason shown.
    let finish: (_ passcode: String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var lock = AppLockStore.shared
    @State private var step: Step
    @State private var first = ""
    @State private var message: Text?

    init(purpose: Purpose, finish: @escaping (_ passcode: String) async throws -> Void) {
        self.purpose = purpose
        self.finish = finish
        _step = State(initialValue: purpose == .turnOn || purpose == .decoy ? .new : .current)
    }

    var body: some View {
        NavigationStack {
            PasscodePad(
                title: title,
                message: lock.retryAfter.map { Text("Try again at \($0, format: .dateTime.hour().minute())") } ?? message,
                isDisabled: step == .current && lock.retryAfter != nil,
                submit: entered,
            )
            // A new pad per step, so the dots start empty.
            .id(step)
            .padding(Spacing.xxxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }

    private var title: Text {
        switch (step, purpose) {
        case (.current, _): Text("Enter Your Passcode")
        case (.new, .decoy): Text("Create a Decoy Passcode")
        case (.new, .change): Text("Enter a New Passcode")
        case (.new, _): Text("Create a Piru Passcode")
        case (.again, _): Text("Enter It Again")
        }
    }

    private func entered(_ code: String) async -> Bool {
        switch step {
        case .current:
            guard await lock.confirm(code) == .accepted else { return false }
            message = nil
            if purpose == .turnOff || purpose == .confirm {
                return await finished(code)
            }
            step = .new
            return true
        case .new:
            first = code
            message = nil
            step = .again
            return true
        case .again:
            guard code == first else {
                message = Text("Those didn't match. Start again.")
                step = .new
                return false
            }
            return await finished(code)
        }
    }

    private func finished(_ code: String) async -> Bool {
        do {
            try await finish(code)
            dismiss()
            return true
        } catch PasscodeVault.VaultError.codeInUse {
            message = Text("That passcode is already in use. Choose another.")
        } catch {
            message = Text("Couldn't save the passcode. Try again.")
        }
        if step == .again { step = .new }
        return false
    }
}
