import SwiftData
import SwiftUI

/// Join with a Code, on the new device: type or scan the code another device shows and tap Join.
/// A typed code then shows the three words and the other device's name to confirm here too; a
/// scanned code needs no words. Presented from Settings ▸ Sharing, from a `piru://sync-join` link
/// (which only fills the code), or from the onboarding sync step.
struct SyncJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var model = SyncJoinModel()
    @State private var text: String
    /// The invite a link or the scanner filled the field with; its secret counts only while the
    /// field still holds its code.
    @State private var scanned: SyncJoinInvite?
    /// Any record on this device; assumed until counted, so a join asks rather than not.
    @State private var hasEntries = true
    #if os(iOS)
        @State private var scanning = false
    #endif

    init(invite: SyncJoinInvite? = nil) {
        _text = State(initialValue: invite?.code.text ?? "")
        _scanned = State(initialValue: invite)
    }

    var body: some View {
        List {
            switch model.phase {
            case .entering, .connecting:
                entry
            case let .confirming(confirmation):
                SyncGuestConfirmSection(
                    confirmation: confirmation, hasEntries: hasEntries, fromLink: scanned?.source != .camera, model: model,
                )
            case let .joining(confirmation):
                SyncGuestWaitingSection(confirmation: confirmation)
            case .joined:
                SyncJoinOutcomeSection(
                    symbol: "checkmark.circle", title: "Joined",
                    detail: "Your journal is coming over from your other devices.",
                )
            case .declined:
                SyncJoinOutcomeSection(
                    symbol: "xmark.circle", title: "Not Joined",
                    detail: "Nothing was joined or shared. To join, start again with a new code.",
                )
            case let .stopped(problem):
                SyncJoinOutcomeSection(symbol: "exclamationmark.triangle", title: "Not Joined", detail: problem.message)
            }
        }
        .themedPage()
        .navigationTitle("Join with a Code")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if case .joined = model.phase {
                    Button("Done") { dismiss() }
                } else {
                    Button("Cancel", role: .cancel) {
                        model.cancel()
                        dismiss()
                    }
                }
            }
        }
        // A store that cannot be counted is treated as holding records, so the join asks.
        .task { hasEntries = (try? SyncJoinLocalData.hasRecords(in: modelContext)) ?? true }
        .onDisappear { model.cancel() }
        #if os(iOS)
            .sheet(isPresented: $scanning) {
                PairingScannerSheet(accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil }) { url in
                    scanning = false
                    if let invite = SyncJoinInvite(parsing: url.absoluteString, source: .camera) {
                        scanned = invite
                        text = invite.code.text
                    }
                }
            }
        #endif
    }

    private func join() {
        model.join(text, scanned: scanned, hasEntries: hasEntries)
    }

    private var entry: some View {
        Section {
            TextField(text: $text, prompt: Text(verbatim: "4 orange tiger lemon")) {
                Text("Code")
            }
            .neverAutocapitalize()
            .autocorrectionDisabled()
            .submitLabel(.join)
            .onSubmit(join)
            .disabled(model.isWorking)
            Button(action: join) {
                if model.isWorking {
                    Label { Text("Connecting…") } icon: { ProgressView() }
                } else {
                    Text("Join")
                }
            }
            .disabled(model.isWorking || text.trimmingCharacters(in: .whitespaces).isEmpty)
            #if os(iOS)
                Button {
                    scanning = true
                } label: {
                    Label("Scan Code", systemImage: "qrcode.viewfinder")
                }
                .disabled(model.isWorking)
            #endif
        } footer: {
            if model.invalidCode {
                Text(SyncJoinProblem.invalidCode.message)
            } else {
                Text("On a device that has your journal, go to Settings ▸ Sharing ▸ Add a Device to get a code.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The new device's own check. A typed code shows the words and the other device's name, and
/// nothing joins until the person taps They Match. A scanned code reaches here when it came from a
/// link, which anyone could have sent, or on a device that already holds entries: either way the
/// person sees whose journal it is and where this device's entries go before they go.
private struct SyncGuestConfirmSection: View {
    let confirmation: SyncJoinConfirmation
    let hasEntries: Bool
    let fromLink: Bool
    let model: SyncJoinModel

    private var note: LocalizedStringKey? {
        if fromLink, confirmation.scanned {
            return "This device's entries, and everything you log here from now on, go to \(confirmation.host.name)'s journal and its devices."
        }
        return hasEntries
            ? "This device already has entries. Joining adds them, and everything else in Piru here, to \(confirmation.host.name)'s journal, and its devices get them."
            : nil
    }

    var body: some View {
        if confirmation.scanned {
            SyncConfirmSection(
                title: "Join \(confirmation.host.name)'s journal?", words: nil, note: note,
                confirmTitle: "Join", declineTitle: nil,
                confirm: model.match, decline: model.decline,
            )
        } else {
            SyncConfirmSection(
                title: "Join \(confirmation.host.name)'s journal?", words: confirmation.words,
                instruction: "Check that \(confirmation.host.name) shows these three words.", note: note,
                confirm: model.match, decline: model.decline,
            )
        }
    }
}

/// Confirmed here: waiting for the other device to add this one, with the words still up for a
/// typed code.
private struct SyncGuestWaitingSection: View {
    let confirmation: SyncJoinConfirmation

    var body: some View {
        Section {
            if !confirmation.scanned {
                SyncCheckWords(words: confirmation.words)
                    .listRowInsets(EdgeInsets())
            }
            Label { Text("Joining…") } icon: { ProgressView() }
        } footer: {
            if confirmation.scanned {
                Text("Waiting for \(confirmation.host.name) to add this device.")
            } else {
                Text("Waiting for \(confirmation.host.name) to confirm the same words.")
            }
        }
        .listRowBackground(CardBackground())
    }
}
