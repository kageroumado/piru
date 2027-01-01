import SwiftUI

extension View {
    /// Unlocks an encrypted backup once `backup` is set: asks for its passphrase
    /// in an alert (again, with the reason, after a wrong one), or opens it with
    /// this device's backup key when it was sealed with that, asking for the
    /// key of the device that made it when this device lacks it. Hands the
    /// payload, with whether this device's own key sealed it, to `onUnlock`
    /// and clears `backup` either way.
    func backupPassphraseAlert(
        for backup: Binding<BackupFileImport.LockedBackup?>,
        onUnlock: @escaping (BackupFileImport.Unlocked) -> Void,
    ) -> some View {
        modifier(BackupPassphraseAlert(backup: backup, onUnlock: onUnlock))
    }
}

private struct BackupPassphraseAlert: ViewModifier {
    @Binding var backup: BackupFileImport.LockedBackup?
    let onUnlock: (BackupFileImport.Unlocked) -> Void

    @State private var passphrase = ""
    @State private var showingPrompt = false
    /// Why the last passphrase didn't open the backup, shown when the prompt returns.
    @State private var promptFailure: String?
    /// Why a backup sealed with a device key didn't open.
    @State private var keyFailure: String?
    /// A backup sealed with a device key this device lacks, until a typed key opens it.
    @State private var needsKey: BackupFileImport.LockedBackup?
    /// The payload the typed key opened, handed on once the key sheet has closed.
    @State private var openedWithKey: BackupFileImport.Unlocked?

    func body(content: Content) -> some View {
        content
            .onChange(of: backup?.id) { _, id in
                guard id != nil, let backup else { return }
                if backup.needsPassphrase {
                    showingPrompt = true
                } else {
                    unlock(backup, passphrase: nil)
                }
            }
            .alert("Enter Passphrase", isPresented: $showingPrompt) {
                SecureField("Passphrase", text: $passphrase)
                #if canImport(UIKit)
                    .textContentType(.password)
                #endif
                Button("Cancel", role: .cancel) { finish() }
                Button("Unlock") {
                    if let backup { unlock(backup, passphrase: passphrase) }
                }
                .disabled(passphrase.isEmpty)
            } message: {
                Text(promptFailure ?? String(localized: "This backup is encrypted. Enter the passphrase it was made with."))
            }
            .alert("Restore Failed", isPresented: keyFailureBinding, presenting: keyFailure) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
            .sheet(item: $needsKey, onDismiss: handOnOpenedWithKey) { locked in
                EnterBackupKeySheet(purpose: .backupFile) { text in
                    openedWithKey = try await BackupFileImport.unlock(locked, keyText: text)
                }
            }
    }

    private var keyFailureBinding: Binding<Bool> {
        Binding(get: { keyFailure != nil }, set: { if !$0 { keyFailure = nil } })
    }

    private func unlock(_ locked: BackupFileImport.LockedBackup, passphrase: String?) {
        Task {
            do {
                let unlocked = try await BackupFileImport.unlock(locked, passphrase: passphrase)
                finish()
                onUnlock(unlocked)
            } catch BackupCrypto.BackupError.deviceKeyUnavailable {
                // Made on another device whose key never reached this one:
                // the key that device shows opens it here.
                finish()
                needsKey = locked
            } catch {
                if locked.needsPassphrase {
                    self.passphrase = ""
                    promptFailure = error.localizedDescription
                    showingPrompt = true
                } else {
                    finish()
                    keyFailure = error.localizedDescription
                }
            }
        }
    }

    /// The caller's next step (a merge-or-replace dialog) is presented only
    /// once the key sheet is gone.
    private func handOnOpenedWithKey() {
        guard let unlocked = openedWithKey else { return }
        openedWithKey = nil
        onUnlock(unlocked)
    }

    private func finish() {
        backup = nil
        passphrase = ""
        promptFailure = nil
    }
}
