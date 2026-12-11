import SwiftUI

/// Devices & Backup ▸ How Your Journal Is Protected: the cryptography behind
/// encrypted backups, exports and Send & Receive Journal.
struct JournalProtectionView: View {
    @Environment(\.profileDirectory) private var directory

    var body: some View {
        List {
            Section {
                HowItWorksRow(
                    icon: "lock.shield",
                    title: "Strong encryption",
                    detail: "Encrypted with AES-256-GCM. Tampering is detected and refused.",
                )
                if directory.showsSyncedOwnerJournal {
                    HowItWorksRow(
                        icon: "laptopcomputer.and.iphone",
                        title: "Send & Receive Journal",
                        detail: "Each change is signed with Ed25519 and encrypted with its own ChaCha20-Poly1305 key, which is encrypted to every receiving device with HPKE (X25519). A device's keys never leave it.",
                    )
                }
                HowItWorksRow(
                    icon: "key.horizontal",
                    title: "Passphrase backups",
                    detail: "Encrypted exports turn your passphrase into a key with 600,000 rounds of PBKDF2. Piru keeps no copy of the passphrase and cannot recover it. Plain exports are unencrypted.",
                )
                HowItWorksRow(
                    icon: "checkmark.shield",
                    title: "Restores keep a copy",
                    detail: "Replacing your journal on a restore puts the current one in Saved Copies first.",
                )
            }
        }
        .themedPage()
        .navigationTitle("How Your Journal Is Protected")
        .inlineNavigationTitle()
    }
}

private struct HowItWorksRow: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            Image(systemName: icon).font(.piru(.title3)).foregroundStyle(Theme.accent).frame(width: IconSize.iconSmall)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).sectionLabel()
                Text(detail).captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .listRowBackground(CardBackground())
    }
}
