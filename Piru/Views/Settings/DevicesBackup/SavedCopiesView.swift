import SwiftUI

/// Devices & Backup ▸ Saved Copies: the stores Piru set aside, after an
/// upgrade hiccup or before a restore, a replace or a merge, each ready to
/// restore.
struct SavedCopiesView: View {
    let model: DataStorageModel

    @State private var pendingRestore: RecoverableStore?
    @State private var restoreComplete = false

    var body: some View {
        List {
            SavedCopiesSection(
                stores: model.recoverable,
                isLoading: model.loadingRecoverable,
                onSelect: { pendingRestore = $0 },
            )
        }
        .themedPage()
        .navigationTitle("Saved Copies")
        .inlineNavigationTitle()
        .alert("Restore This Copy?", isPresented: restoreConfirmBinding, presenting: pendingRestore) { store in
            Button("Restore", role: .destructive) { restore(store) }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: { store in
            Text("This replaces your current data with the \(SavedCopyFormat.rowCountText(store.rowCount)) in this copy. Your current journal is saved to Saved Copies first. Restart Piru to load it.")
        }
        .alert("Restored", isPresented: $restoreComplete) {
            Button("OK", role: .cancel) {}
        } message: {
            if let linksUp = model.restoredLinksUp {
                let message = "\(String(localized: "Your data was restored. Restart Piru to load it.")) \(linksUp.message)"
                Text(message)
            } else {
                Text("Your data was restored. Restart Piru to load it.")
            }
        }
    }

    private var restoreConfirmBinding: Binding<Bool> {
        Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })
    }

    private func restore(_ store: RecoverableStore) {
        pendingRestore = nil
        Task(name: "Restore saved copy") {
            restoreComplete = await model.restoreRecoverable(store)
        }
    }
}

private struct SavedCopiesSection: View {
    let stores: [RecoverableStore]
    let isLoading: Bool
    let onSelect: (RecoverableStore) -> Void

    var body: some View {
        Section {
            if isLoading {
                HStack { ProgressView(); Text("Checking for saved copies…").foregroundStyle(Theme.secondaryLabel) }
                    .listRowBackground(CardBackground())
            } else if stores.isEmpty {
                Label("No saved copies on this device.", systemImage: "checkmark.shield")
                    .foregroundStyle(Theme.secondaryLabel).font(.footnote)
                    .listRowBackground(CardBackground())
            } else {
                ForEach(stores) { store in
                    SavedCopyRow(store: store) { onSelect(store) }
                }
            }
        } footer: {
            Text("Piru keeps a copy of your journal before it restores, merges or replaces it, and when it recovers a damaged file.")
                .wrappingFooter()
        }
    }
}

private struct SavedCopyRow: View {
    let store: RecoverableStore
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: store.isIntentional ? "clock.arrow.circlepath" : "exclamationmark.arrow.circlepath")
                    .font(.piru(.title3))
                    .foregroundStyle(store.isIntentional ? Theme.secondaryLabel : .cautionAccent)
                    .frame(width: IconSize.iconSmall)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(SavedCopyFormat.reasonTitle(store.reason)).foregroundStyle(.primary)
                    Text(SavedCopyFormat.subtitle(for: store)).captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(SavedCopyFormat.subtitle(for: store, separator: ", "))
                }
                Spacer(minLength: 0)
                if store.rowCount > 0 {
                    Text("Restore").font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.rowCount <= 0)
        .listRowBackground(CardBackground())
    }
}

/// How a saved copy names itself, and how its size and record count read.
private enum SavedCopyFormat {
    static func reasonTitle(_ reason: String) -> LocalizedStringKey {
        switch reason {
        case "corrupt": "Auto-recovered Data"
        case "predelete": "Before You Deleted Everything"
        case "prerestore", "before-manual-restore": "Before a Restore"
        case "prepsid": "Before an Update"
        case StoreRecovery.mergeReason: "Before a Merge"
        case StoreRecovery.mergeUndoReason: "Before a Merge Was Undone"
        case StoreRecovery.journalToolsReason: "Before a Journal Tool"
        case "empty-before-recovery": "Recovered Data"
        default: "Saved Copy"
        }
    }

    static func subtitle(for store: RecoverableStore, separator: String = " · ") -> String {
        let rows = store.rowCount > 0 ? rowCountText(store.rowCount) : String(localized: "unreadable")
        let when = store.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "unknown date")
        return [rows, ByteCountFormatter.string(fromByteCount: store.bytes, countStyle: .file), when].joined(separator: separator)
    }

    static func rowCountText(_ count: Int) -> String {
        String(localized: "\(count) records")
    }
}
