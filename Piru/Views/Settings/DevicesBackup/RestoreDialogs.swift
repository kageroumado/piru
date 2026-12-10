import SwiftData
import SwiftUI

extension View {
    /// The Merge or Replace choice for the restore `model` holds. While Send &
    /// Receive Journal is on and a replace would reach the owner's other
    /// devices, the replace turns it off on this device first.
    func restoreStrategyDialog(isPresented: Binding<Bool>, model: DataStorageModel) -> some View {
        modifier(RestoreStrategyDialog(isPresented: isPresented, model: model))
    }

    /// The one-shot result alert of `model`: an export that failed, an import
    /// or a restore that landed.
    func noticeAlert(_ model: DataStorageModel) -> some View {
        modifier(NoticeAlert(model: model))
    }
}

private struct RestoreStrategyDialog: ViewModifier {
    @Binding var isPresented: Bool
    let model: DataStorageModel

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Restore Backup", isPresented: $isPresented, titleVisibility: .visible) {
                Button("Merge With Current Data") { execute(.merge) }
                if model.replaceTurnsSyncOff {
                    Button("Replace on This Device Only", role: .destructive) { execute(.replace, turningSyncOff: true) }
                } else {
                    Button("Replace Everything", role: .destructive) { execute(.replace) }
                }
                Button("Cancel", role: .cancel) { model.clearPending() }
            } message: {
                if model.replaceTurnsSyncOff {
                    Text("Turns Send & Receive Journal off. This device keeps only the file's entries, and your current journal goes to Saved Copies first. Your other devices keep theirs, and turning it back on brings their entries back.")
                } else {
                    Text("Merge keeps your current entries and adds the backup's. Replace deletes your current data first (a recovery snapshot is taken automatically) and restores only the backup.")
                }
            }
    }

    private func execute(_ strategy: BackupManager.RestoreStrategy, turningSyncOff: Bool = false) {
        Task { await model.executeRestore(strategy, context: modelContext, turningSyncOff: turningSyncOff) }
    }
}

private struct NoticeAlert: ViewModifier {
    let model: DataStorageModel

    func body(content: Content) -> some View {
        content
            .alert(model.notice?.title ?? "", isPresented: noticeBinding, presenting: model.notice) { _ in
                Button("OK", role: .cancel) {}
            } message: { notice in
                Text(notice.message)
            }
    }

    private var noticeBinding: Binding<Bool> {
        Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    }
}
