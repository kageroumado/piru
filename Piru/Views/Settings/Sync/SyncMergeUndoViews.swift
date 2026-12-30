import SwiftUI

/// The account's journal is on other devices and this one holds entries of its own: the question
/// before the two become one, as a sheet over a screen that has no room for the card itself.
struct SyncAccountMergeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = SyncDevicesModel.shared
    /// The devices the journals were merged with, once they were.
    @State private var merged: [String]?

    var body: some View {
        List {
            if let merged {
                SyncJoinOutcomeSection(
                    symbol: "arrow.triangle.merge", title: "Journals Merged",
                    detail: "On this device and \(merged.formatted(.list(type: .and))). To undo, open Your Devices.",
                )
            } else if let merge = model.accountMerge {
                SyncAccountJournalSection(merge: merge, model: model) { merged = merge.devices }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
                    .listRowBackground(Color.clear)
            }
        }
        .themedPage()
        .inlineNavigationTitle()
        .toolbar {
            if merged != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            } else {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .task {
            await model.load()
            closeIfAnswered()
        }
        .onChange(of: model.accountMerge == nil) { closeIfAnswered() }
    }

    /// Answered from another screen, or kept separate here: nothing is left to ask. While this
    /// screen's own merge runs the model is busy, and the outcome follows.
    private func closeIfAnswered() {
        if model.accountMerge == nil, merged == nil, !model.isBusy {
            dismiss()
        }
    }
}

/// The question as one card, on whatever screen it holds up: the Apple Account has a journal on
/// other devices, this device holds entries of its own, and the two answers.
struct SyncAccountJournalSection: View {
    let merge: SyncAccountMerge
    let model: SyncDevicesModel
    /// The two journals became one.
    var merged: () -> Void = {}

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Your Apple Account has another journal")
                    place.captionSecondary()
                }
            } icon: {
                Image(systemName: "laptopcomputer.and.iphone")
            }
            if model.mergeCopyFailed {
                SyncFailureLine(text: SyncJoinProblem.noCopy.message)
            } else if model.actionFailed || model.accountMergeStillAsks {
                SyncFailureLine(text: "That didn't work. Unlock this device, check your connection and try again.")
            }
            Button {
                Task(name: "Merge into the account's journal") {
                    if await model.confirmAccountMerge() == .merged {
                        merged()
                    }
                }
            } label: {
                SyncActionLabel(title: "Merge Both Journals", isWorking: model.isBusy)
            }
            Button("Keep Them Separate") {
                Task(name: "Keep the account's journal separate") { await model.declineAccountMerge() }
            }
        } footer: {
            Text(SyncMergeNote.text)
                .wrappingFooter()
        }
        .disabled(model.isBusy)
        .listRowBackground(CardBackground())
    }

    /// Where that journal is, and since when.
    private var place: Text {
        let devices = merge.devices.formatted(.list(type: .and))
        if let since = merge.since {
            return Text("On \(devices) since \(since, format: .dateTime.day().month()).")
        }
        return Text("On \(devices).")
    }
}

/// The merge this device can still take back: who with and until when, and Undo Merge. While the
/// merged journal has a device besides the two that merged, why it cannot be undone.
struct SyncMergeUndoSection: View {
    let merge: SyncMergeUndo
    let model: SyncDevicesModel
    @State private var asking = false

    private var partners: String {
        merge.devices.formatted(.list(type: .and))
    }

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Merged with \(partners)")
                    Group {
                        if case let .otherDevices(names) = model.mergeUndoBlocked {
                            Text("\(merge.mergedAt, format: .dateTime.day().month()). To undo, first remove \(names.formatted(.list(type: .and))) from your devices.")
                        } else {
                            Text("\(merge.mergedAt, format: .dateTime.day().month()). You can undo until \(merge.availableUntil, format: .dateTime.day().month()).")
                        }
                    }
                    .captionSecondary()
                }
            } icon: {
                Image(systemName: "arrow.triangle.merge")
            }
            if model.mergeUndoBlocked == nil {
                Button("Undo Merge") { asking = true }
                    .disabled(model.isBusy)
                    .confirmationDialog(
                        String(localized: "Undo the merge with \(partners)?"), isPresented: $asking,
                        titleVisibility: .visible,
                    ) {
                        Button("Undo Merge", role: .destructive) {
                            Task(name: "Undo the merge") { await model.undoMerge() }
                        }
                    } message: {
                        Text("This device reverts to its pre-merge journal and disconnects from your other devices. Entries logged since the merge move to Saved Copies.")
                    }
            }
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                    .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The other device undid the merge on its side: go back here too, or keep the merged journal.
struct SyncMergeUndoneSection: View {
    let device: String
    let model: SyncDevicesModel
    @State private var asking = false

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(device) undid the merge")
                    Text("It reverted to its previous journal, and this device is no longer linked to it.")
                        .captionSecondary()
                }
            } icon: {
                Image(systemName: "arrow.uturn.backward.circle")
            }
            if model.mergeUndoBlocked == nil {
                Button("Undo Merge") { asking = true }
                    .disabled(model.isBusy)
                    .confirmationDialog(
                        String(localized: "Undo the merge with \(device)?"), isPresented: $asking,
                        titleVisibility: .visible,
                    ) {
                        Button("Undo Merge", role: .destructive) {
                            Task(name: "Undo the merge") { await model.undoMerge() }
                        }
                    } message: {
                        Text("This device reverts to its pre-merge journal and disconnects from your other devices. Entries logged since the merge move to Saved Copies.")
                    }
            }
            Button("Keep the Merged Journal") { model.keepMerge() }
                .disabled(model.isBusy)
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
                    .wrappingFooter()
            } else if case let .otherDevices(names) = model.mergeUndoBlocked {
                Text("To undo the merge here too, first remove \(names.formatted(.list(type: .and))) from your devices.")
                    .wrappingFooter()
            } else {
                Text("Undoing the merge moves entries logged since the merge to Saved Copies.")
                    .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The journal from before the merge is back in place and opens at the next launch.
struct SyncRestartSection: View {
    var body: some View {
        Section {
            VStack(spacing: Spacing.md) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.largeTitle)
                    .foregroundStyle(Theme.accent)
                Text("Merge Undone")
                    .font(.headline)
                Text("Restart Piru to see your pre-merge journal.")
                    .multilineTextAlignment(.center)
                    .captionSecondary()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        }
        .listRowBackground(CardBackground())
    }
}

#Preview("Account journal question") {
    List {
        SyncAccountJournalSection(
            merge: SyncAccountMerge(
                journal: UUID(), devices: ["iPhone"], deviceIDs: [], since: Date(timeIntervalSinceNow: -86400),
            ),
            model: SyncDevicesModel.shared,
        )
    }
    .themedPage()
}
