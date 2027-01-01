import SwiftUI

/// Sets the passphrase that encrypts a new backup: entered twice, with
/// live length and match feedback, which an alert has no room for.
struct PassphraseSheet: View {
    let onSubmit: (String) -> Void

    /// Minimum length for a *new* passphrase. A backup file is offline-attackable
    /// forever, so the floor is deliberately above the 8-char minimum; 600k-round
    /// PBKDF2 raises the cost-per-guess on top of this.
    private static let minLength = 12

    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""

    private var isValid: Bool {
        passphrase.count >= Self.minLength && passphrase == confirmation
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SecureField("Passphrase", text: $passphrase)
                        .passphraseEntry()
                    SecureField("Confirm Passphrase", text: $confirmation)
                        .passphraseEntry()
                } footer: {
                    strengthFooter
                        .wrappingFooter()
                }
                .listRowBackground(CardBackground())

                Section {
                    Label {
                        Text("If you lose this passphrase, the backup can't be recovered. There is no reset.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
                    }
                    .font(.footnote)
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Set a Passphrase")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Encrypt") { onSubmit(passphrase) }
                        .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var strengthFooter: some View {
        if passphrase.isEmpty {
            Text("Use at least \(Self.minLength) characters. A phrase of several words is stronger and easier to remember than a short password.")
        } else if passphrase.count < Self.minLength {
            Text("Too short. Use at least \(Self.minLength) characters.").foregroundStyle(.cautionText)
        } else if passphrase != confirmation {
            Text("Passphrases don't match yet.").foregroundStyle(Theme.secondaryLabel)
        } else {
            Label("Passphrases match.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        }
    }
}

private extension View {
    /// A passphrase field: offered to the system as a password, with no
    /// autocorrection or autocapitalization.
    func passphraseEntry() -> some View {
        autocorrectionDisabled()
            .neverAutocapitalize()
        #if !os(Android)
            .textContentType(.password)
        #endif
    }
}
