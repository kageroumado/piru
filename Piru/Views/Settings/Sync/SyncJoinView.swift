import SwiftData
import SwiftUI

/// Connect with a Code, on the device that takes the other one's code: scan it, or type it and
/// tap Continue. A typed code then shows the three words and the other device's name to confirm
/// here too; a scanned code needs no words. A device that holds entries of its own gets the merge
/// question. Presented by ``SyncConnectView``, from a `piru://sync-join` link (which only fills
/// the code), or from the onboarding step.
struct SyncJoinView: View {
    /// Switches the sheet to showing this device's own code; `nil` where it has no other face.
    var switchFace: (() -> Void)?
    /// Leaves for Sharing; `nil` where there is no Sharing to go to.
    var openSharing: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var model = SyncJoinModel()
    @State private var text: String
    /// The invite a link or the scanner filled the field with; its secret counts only while the
    /// field still holds its code.
    @State private var scanned: SyncJoinInvite?

    init(invite: SyncJoinInvite? = nil, switchFace: (() -> Void)? = nil, openSharing: (() -> Void)? = nil) {
        self.switchFace = switchFace
        self.openSharing = openSharing
        _text = State(initialValue: invite?.code.text ?? "")
        _scanned = State(initialValue: invite)
    }

    var body: some View {
        List {
            switch model.phase {
            case .entering, .connecting:
                SyncJoinEntrySection(text: $text, scanned: $scanned, model: model, join: join, joinScanned: join)
                if !model.isWorking {
                    if let switchFace {
                        Section {
                            Button(action: switchFace) {
                                Label("Show This Device's Code Instead", systemImage: "qrcode")
                            }
                        }
                        .listRowBackground(CardBackground())
                    }
                    if let openSharing {
                        SyncWrongDoorSection(detail: "Don't use their code. A code merges their journal into yours.") {
                            model.cancel()
                            openSharing()
                        }
                    }
                }
            case let .confirming(confirmation):
                SyncGuestConfirmSection(confirmation: confirmation, fromLink: scanned?.source != .camera, model: model)
            case let .confirmingMerge(confirmation):
                if let question = model.shareQuestion {
                    SyncShareQuestionSection(question: question, share: model)
                } else {
                    SyncMergeQuestionSection(
                        confirmation: confirmation, isHost: false, share: model, merge: model.match,
                    )
                }
            case let .joining(confirmation):
                SyncGuestWaitingSection(confirmation: confirmation)
            case .joined:
                if model.mergedJournals {
                    SyncJoinOutcomeSection(
                        symbol: "arrow.triangle.merge", title: "Journals Merged",
                        detail: "Entries from your other devices are syncing. To undo, open Your Devices.",
                    )
                } else {
                    SyncJoinOutcomeSection(
                        symbol: "checkmark.circle", title: "Connected",
                        detail: "Your journal is syncing from your other devices.",
                    )
                }
            case let .asksToShare(name):
                if let question = model.shareQuestion {
                    SyncShareQuestionSection(question: question, share: model)
                } else {
                    SyncShareAskSection(name: name, share: model)
                }
            case let .askedToShare(name):
                SyncJoinShareAskedSection(name: name)
            case let .sharedInstead(name):
                SyncSharedInsteadSection(name: name)
            case .declined, .shareDeclined:
                SyncJoinEndedSection(
                    symbol: "xmark.circle",
                    detail: "Nothing was added or shared. To connect, start again with a new code.",
                    retry: retry,
                )
            case let .stopped(problem):
                SyncJoinEndedSection(symbol: "exclamationmark.triangle", detail: problem.message, retry: retry)
            }
        }
        .themedPage()
        .navigationTitle("Connect with a Code")
        .inlineNavigationTitle()
        .toolbar {
            if case .joined = model.phase {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            } else {
                // Closing ends a join in flight; one that has ended has nothing left to cancel.
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        model.cancel()
                        dismiss()
                    }
                }
            }
        }
        .onDisappear { model.cancel() }
    }

    private func join() {
        model.join(text, scanned: scanned, countingIn: modelContext)
    }

    /// The camera read `invite` off the other device's screen: fills the field and joins.
    private func join(_ invite: SyncJoinInvite) {
        scanned = invite
        text = invite.code.text
        model.join(invite.code.text, scanned: invite, countingIn: modelContext)
    }

    /// Back to the code field, empty, after a join that ended.
    private func retry() {
        text = ""
        scanned = nil
        model.resetForRetry()
    }
}

/// Where taking a code starts: the camera (where the device has one) and a photo of the code,
/// then the code field with Paste beside it, and Continue once it holds something. The camera
/// goes on as soon as it reads a code; a photo or a paste fills the field.
private struct SyncJoinEntrySection: View {
    @Binding var text: String
    @Binding var scanned: SyncJoinInvite?
    let model: SyncJoinModel
    let join: () -> Void
    let joinScanned: (SyncJoinInvite) -> Void
    /// A photo or paste held no code.
    @State private var noCode = false
    /// The server this device uses, read once when the section appears.
    @State private var server: SyncServerChoice?

    var body: some View {
        Section {
            #if os(iOS) || os(Android)
                SyncJoinScanButton { invite in
                    noCode = false
                    joinScanned(invite)
                }
            #endif
            PairingPhotoButton(
                accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil },
                onFound: { fill(from: $0.absoluteString, source: .link) },
                onMiss: { noCode = true },
            )
        }
        .disabled(model.isWorking)
        .listRowBackground(CardBackground())

        Section {
            HStack(spacing: Spacing.md) {
                TextField(text: $text, prompt: Text(verbatim: "4 orange tiger lemon")) {
                    Text("Code")
                }
                .accessibilityLabel(Text("Code"))
                .accessibilityIdentifier("sync.manualCode")
                .neverAutocapitalize()
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .onSubmit(join)
                SyncJoinPasteButton { fill(from: $0, source: .link) }
            }
            .disabled(model.isWorking)
        } header: {
            Text("Or type the code")
        } footer: {
            if model.invalidCode || noCode {
                Text(SyncJoinProblem.invalidCode.message)
                    .foregroundStyle(.red)
                    .wrappingFooter()
            } else {
                Text("On a device that has your journal, open Settings ▸ Devices & Backup ▸ Your Devices in Piru and choose Connect with a Code.")
                    .wrappingFooter()
                // A typed code finds a device only on this device's own server.
                if case let .own(host) = server {
                    Text("Server: \(host.name)")
                        .wrappingFooter()
                }
            }
        }
        .listRowBackground(CardBackground())
        .task { server = SyncServerChoice.inUse }

        if model.isWorking {
            Section {
                Label { Text("Connecting…") } icon: { ProgressView() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.md)
            } footer: {
                Text("Keep the code open on your other device.")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .wrappingFooter()
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } else if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            Section {
                GlassPillButton(title: "Continue", action: join)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    /// Puts the code in `input` in the field, with its secret when a link carried one.
    private func fill(from input: String?, source: SyncJoinInvite.Source) {
        guard let invite = input.flatMap({ SyncJoinInvite(parsing: $0, source: source) }) else {
            noCode = true
            return
        }
        noCode = false
        scanned = invite
        text = invite.code.text
    }
}

/// Paste, at the end of the code field.
private struct SyncJoinPasteButton: View {
    let paste: (String?) -> Void

    var body: some View {
        #if os(iOS)
            // The system's paste control reads the pasteboard without asking first.
            PasteButton(payloadType: String.self) { @Sendable texts in
                Task { @MainActor in paste(texts.first) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
        #else
            Button {
                paste(PlatformPasteboard.string)
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        #endif
    }
}

#if os(iOS) || os(Android)
    /// Scan Code: the camera, in a sheet this one row presents. Keep the sheet on this row: on
    /// the `Section` it is attached to every row, and the repeated presentations close the Join
    /// screen under the camera.
    private struct SyncJoinScanButton: View {
        let onScan: (SyncJoinInvite) -> Void
        @State private var scanning = false
        @State private var found: SyncJoinInvite?

        var body: some View {
            Button {
                scanning = true
            } label: {
                Label("Scan Code", systemImage: "qrcode.viewfinder")
            }
            // The join starts once the camera is gone, so the screens that follow never present
            // over its exit.
            .sheet(isPresented: $scanning, onDismiss: {
                if let invite = found {
                    found = nil
                    onScan(invite)
                }
            }) {
                PairingScannerSheet(
                    title: "Scan Code",
                    accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil },
                ) { url in
                    // A code read while the sheet is closing joins nothing.
                    guard scanning else { return }
                    found = SyncJoinInvite(parsing: url.absoluteString, source: .camera)
                    scanning = false
                }
            }
        }
    }
#endif

/// How a join ended without joining: what happened, and Try Again.
private struct SyncJoinEndedSection: View {
    let symbol: String
    let detail: LocalizedStringKey
    let retry: () -> Void

    var body: some View {
        SyncJoinOutcomeSection(symbol: symbol, title: "Not Connected", detail: detail)
        Section {
            Button("Try Again", action: retry)
        }
        .listRowBackground(CardBackground())
    }
}

/// This device's own check. A typed code shows the words and the other device's name, and
/// nothing connects until the person taps They Match. A scanned code reaches here when it came
/// from a link, which anyone could have sent: the person sees which device's journal this one
/// takes up before it does.
private struct SyncGuestConfirmSection: View {
    let confirmation: SyncJoinConfirmation
    let fromLink: Bool
    let model: SyncJoinModel

    var body: some View {
        if confirmation.scanned {
            SyncConfirmSection(
                title: "Connect to \(confirmation.host.name)?", words: nil,
                note: fromLink
                    ? "Everything you log here from now on goes to the journal on \(confirmation.host.name) and its other devices."
                    : nil,
                confirmTitle: "Connect", declineTitle: nil,
                confirm: model.match, decline: model.decline,
            )
        } else {
            SyncConfirmSection(
                title: "Connect to \(confirmation.host.name)?", words: confirmation.words,
                instruction: "Check that \(confirmation.host.name) shows these three words.",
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
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            Label { Text("Connecting…") } icon: { ProgressView() }
        } footer: {
            Text("Waiting for \(confirmation.host.name) to add this device.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}
