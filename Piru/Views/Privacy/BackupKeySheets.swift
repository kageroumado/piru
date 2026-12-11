import SwiftUI

/// The backup key, shown for the user to keep somewhere of their own.
struct BackupKeySheet: View {
    let key: String

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    /// The key's 16 groups, four to a line.
    private var lines: String {
        let groups = key.split(separator: " ")
        return stride(from: 0, to: groups.count, by: 4)
            .map { groups[$0 ..< min($0 + 4, groups.count)].joined(separator: " ") }
            .joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(lines)
                        .font(.system(.title3, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.sm)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .accessibilityLabel(Text("Backup Key"))
                        .accessibilityValue(Text(key))
                    Button(copied ? "Copied" : "Copy") {
                        PlatformPasteboard.copySecret(key)
                        copied = true
                    }
                } footer: {
                    Text("Keep it where you keep passwords. Anyone who has it can open your Piru backups.")
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Backup Key")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Asks for a backup key another device showed.
struct EnterBackupKeySheet: View {
    /// What the key is entered for, which decides what the sheet says it does.
    enum Purpose {
        /// The key becomes this device's backup key.
        case thisDevice
        /// The key opens one backup file and is kept nowhere.
        case backupFile
    }

    var purpose = Purpose.thisDevice
    /// Takes the key as typed. Throwing keeps the sheet up with the reason shown.
    let submit: (_ text: String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Backup Key", text: $text, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(4, reservesSpace: true)
                        .autocorrectionDisabled()
                        .neverAutocapitalize()
                } footer: {
                    if let message {
                        Text(message).foregroundStyle(.cautionText)
                    } else {
                        switch purpose {
                        case .thisDevice:
                            Text("The 64 characters another of your devices shows under Show Backup Key. Piru's backups on this device are encrypted with it from then on.")
                        case .backupFile:
                            Text("This backup opens with the backup key of the device that made it: the 64 characters that device shows under Show Backup Key.")
                        }
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Enter a Backup Key")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Key", action: use)
                        .disabled(BackupCrypto.parseKeyText(text) == nil || isWorking)
                }
            }
            .onChange(of: text) { message = nil }
        }
        .presentationDetents([.medium])
    }

    private func use() {
        isWorking = true
        Task(name: "Enter backup key") {
            defer { isWorking = false }
            do {
                try await submit(text)
                dismiss()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
