import SwiftUI

/// The account's journal is on other devices and this one holds entries of its own: the question
/// before the two become one, asked in a sheet from wherever the switch was turned on.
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
                SyncAccountMergeQuestion(
                    merge: merge, model: model, merged: { merged = merge.devices }, declined: { dismiss() },
                )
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

    /// Answered from another screen: nothing is left to ask. While this screen's own answer
    /// runs the model is busy, and the outcome follows.
    private func closeIfAnswered() {
        if model.accountMerge == nil, merged == nil, !model.isBusy {
            dismiss()
        }
    }
}

/// The two tiles and the two answers.
private struct SyncAccountMergeQuestion: View {
    let merge: SyncAccountMerge
    let model: SyncDevicesModel
    let merged: () -> Void
    let declined: () -> Void
    /// Merge Both Journals ran and the question still waits.
    @State private var notMerged = false

    var body: some View {
        Section {
            VStack(spacing: Spacing.xxl) {
                Text("Are both of these yours?")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: Spacing.xl) {
                    SyncJournalTile(
                        symbol: ThisDevice.symbol, device: Text(ThisDevice.title), owner: model.holdings?.owner ?? "",
                        holdings: model.holdings,
                    )
                    SyncJournalTile(
                        symbol: "laptopcomputer.and.iphone", device: Text(verbatim: merge.devices.formatted(.list(type: .and))),
                        caption: "The journal on your Apple Account",
                    )
                }
                Text(SyncMergeNote.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if model.mergeCopyFailed {
                    SyncFailureLine(text: SyncJoinProblem.noCopy.message)
                } else if model.actionFailed || notMerged {
                    SyncFailureLine(text: "That didn't work. Unlock this device, check your connection and try again.")
                }
                VStack(spacing: Spacing.lg) {
                    if model.isBusy {
                        ProgressView()
                    } else {
                        GlassPillButton(title: "Merge Both Journals") {
                            Task(name: "Merge into the account's journal") {
                                await model.confirmAccountMerge()
                                if model.accountMerge == nil, !model.actionFailed {
                                    merged()
                                } else {
                                    notMerged = !model.actionFailed
                                }
                            }
                        }
                        GlassPillButton(title: "Keep Them Separate", prominence: .neutral) {
                            Task(name: "Decline the account's journal") {
                                await model.declineAccountMerge()
                                declined()
                            }
                        }
                        Text("Keeping them separate turns Send & Receive Journal off on this device.")
                            .captionSecondary()
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xxl)
        }
        .listRowBackground(Color.clear)
    }
}

/// Your Devices, while the question above waits for an answer: what it is about, and the way to it.
struct SyncAccountMergePendingSection: View {
    let merge: SyncAccountMerge
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Your journal is also on \(merge.devices.formatted(.list(type: .and)))")
                    Text("This device has entries of its own, so nothing is sent until you choose.")
                        .captionSecondary()
                }
            } icon: {
                Image(systemName: "laptopcomputer.and.iphone")
            }
            Button("Merge or Keep Separate…") { navigator.present(.syncAccountMerge) }
        }
        .listRowBackground(CardBackground())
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
            }
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            }
        }
        .listRowBackground(CardBackground())
        .confirmationDialog(
            String(localized: "Undo the merge with \(partners)?"), isPresented: $asking, titleVisibility: .visible,
        ) {
            Button("Undo Merge", role: .destructive) {
                Task(name: "Undo the merge") { await model.undoMerge() }
            }
        } message: {
            Text("This device goes back to the journal it had before the merge, and leaves your other devices. Entries logged since then go to Saved Copies.")
        }
    }
}

/// The other device undid the merge on its side: go back here too, or keep the merged journal.
struct SyncMergeUndoneSection: View {
    let device: String
    let model: SyncDevicesModel

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(device) undid the merge")
                    Text("It went back to the journal it had before, and this device is no longer one of its devices.")
                        .captionSecondary()
                }
            } icon: {
                Image(systemName: "arrow.uturn.backward.circle")
            }
            if model.mergeUndoBlocked == nil {
                Button("Go Back to Before the Merge") {
                    Task(name: "Undo the merge") { await model.undoMerge() }
                }
                .disabled(model.isBusy)
            }
            Button("Keep the Merged Journal") { model.keepMerge() }
                .disabled(model.isBusy)
        } footer: {
            if model.actionFailed {
                SyncFailureLine(text: "That didn't work. Check your connection and try again.")
            } else if case let .otherDevices(names) = model.mergeUndoBlocked {
                Text("To go back here too, first remove \(names.formatted(.list(type: .and))) from your devices.")
            } else {
                Text("Going back moves the entries logged since the merge to Saved Copies.")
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
                Text("Close Piru and open it again to see the journal from before the merge.")
                    .multilineTextAlignment(.center)
                    .captionSecondary()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
        }
        .listRowBackground(CardBackground())
    }
}
