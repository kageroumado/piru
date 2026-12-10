import SwiftData
import SwiftUI

/// Join with a Code, on the new device: type the code another device shows and tap Join, or scan
/// it. A typed code then shows the three words and the other device's name to confirm here too; a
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

    init(invite: SyncJoinInvite? = nil) {
        _text = State(initialValue: invite?.code.text ?? "")
        _scanned = State(initialValue: invite)
    }

    var body: some View {
        List {
            switch model.phase {
            case .entering, .connecting:
                SyncJoinEntrySection(text: $text, scanned: $scanned, model: model, join: join, joinScanned: join)
            case let .confirming(confirmation):
                SyncGuestConfirmSection(
                    confirmation: confirmation, hasEntries: hasEntries, fromLink: scanned?.source != .camera, model: model,
                )
            case let .confirmingMerge(confirmation):
                // The merge question: the words are answered, so only whose journal it is and
                // where this device's entries go is left to confirm.
                SyncGuestConfirmSection(
                    confirmation: confirmation.provedByScan(), hasEntries: true, fromLink: false, model: model,
                )
            case let .joining(confirmation):
                SyncGuestWaitingSection(confirmation: confirmation)
            case .joined:
                SyncJoinOutcomeSection(
                    symbol: "checkmark.circle", title: "Joined",
                    detail: "Your journal is coming over from your other devices.",
                )
            case let .asksToShare(name):
                SyncJoinShareAskSection(
                    name: name,
                    accept: { Task(name: "Accept sharing instead") { await model.acceptShare() } },
                    decline: { Task(name: "Decline sharing instead") { await model.declineShare() } },
                )
            case let .askedToShare(name):
                SyncJoinShareAskedSection(name: name)
            case let .sharedInstead(name):
                SyncJoinOutcomeSection(
                    symbol: "person.2", title: "Sharing Instead", detail: "\(name) is in People now. Nothing was joined.",
                )
            case .declined, .shareDeclined:
                SyncJoinEndedSection(
                    symbol: "xmark.circle",
                    detail: "Nothing was joined or shared. To join, start again with a new code.",
                    retry: retry,
                )
            case let .stopped(problem):
                SyncJoinEndedSection(symbol: "exclamationmark.triangle", detail: problem.message, retry: retry)
            }
        }
        .themedPage()
        .navigationTitle("Join with a Code")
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
        // A store that cannot be counted is treated as holding records, so the join asks.
        .task { hasEntries = (try? SyncJoinLocalData.hasRecords(in: modelContext)) ?? true }
        .onDisappear { model.cancel() }
    }

    private func join() {
        model.join(text, scanned: scanned, hasEntries: hasEntries)
    }

    /// The camera read `invite` off the other device's screen: fills the field and joins.
    private func join(_ invite: SyncJoinInvite) {
        scanned = invite
        text = invite.code.text
        model.join(invite.code.text, scanned: invite, hasEntries: hasEntries)
    }

    /// Back to the code field, empty, after a join that ended.
    private func retry() {
        text = ""
        scanned = nil
        model.resetForRetry()
    }
}

/// Where a join starts: the code field with Paste beside it and Join under it, then the camera
/// (where the device has one) and a photo of the code. The camera joins as soon as it reads a
/// code; a photo or a paste fills the field.
private struct SyncJoinEntrySection: View {
    @Binding var text: String
    @Binding var scanned: SyncJoinInvite?
    let model: SyncJoinModel
    let join: () -> Void
    let joinScanned: (SyncJoinInvite) -> Void
    /// A photo or paste held no code.
    @State private var noCode = false

    var body: some View {
        Section {
            HStack(spacing: Spacing.md) {
                TextField(text: $text, prompt: Text(verbatim: "4 orange tiger lemon")) {
                    Text("Code")
                }
                .neverAutocapitalize()
                .autocorrectionDisabled()
                .submitLabel(.join)
                .onSubmit(join)
                SyncJoinPasteButton { fill(from: $0, source: .link) }
            }
            .disabled(model.isWorking)
        } header: {
            Text("Code")
        } footer: {
            if model.invalidCode || noCode {
                Text(SyncJoinProblem.invalidCode.message)
                    .foregroundStyle(.red)
            } else {
                Text("On a device that has your journal, go to Settings ▸ Sharing ▸ Add a Device to get a code.")
            }
        }
        .listRowBackground(CardBackground())

        Section {
            if model.isWorking {
                Label { Text("Connecting…") } icon: { ProgressView() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.md)
            } else {
                GlassPillButton(title: "Join", action: join)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } footer: {
            if model.isWorking {
                Text("Keep Add a Device open on your other device.")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)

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
        SyncJoinOutcomeSection(symbol: symbol, title: "Not Joined", detail: detail)
        Section {
            Button("Try Again", action: retry)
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
            ? "This device already has entries. Joining adds them, with this device's meds, stock and settings, to \(confirmation.host.name)'s journal, and its devices get them."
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
