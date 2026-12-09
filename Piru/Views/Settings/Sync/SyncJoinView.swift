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

    init(invite: SyncJoinInvite? = nil) {
        _text = State(initialValue: invite?.code.text ?? "")
        _scanned = State(initialValue: invite)
    }

    var body: some View {
        List {
            switch model.phase {
            case .entering, .connecting:
                SyncJoinEntrySection(text: $text, scanned: $scanned, model: model, join: join)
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
            ToolbarItem(placement: .cancellationAction) {
                switch model.phase {
                case .joined:
                    Button("Done") { dismiss() }
                case .declined, .stopped:
                    Button("Close") { dismiss() }
                default:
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
    }

    private func join() {
        model.join(text, scanned: scanned, hasEntries: hasEntries)
    }

    /// Back to the code field, empty, after a join that ended.
    private func retry() {
        text = ""
        scanned = nil
        model.resetForRetry()
    }
}

/// Where a join starts: the code field and Join, then the other ways to bring a code in: the
/// camera (where the device has one), a photo or screenshot of it, or its link from the pasteboard.
private struct SyncJoinEntrySection: View {
    @Binding var text: String
    @Binding var scanned: SyncJoinInvite?
    let model: SyncJoinModel
    let join: () -> Void
    /// A photo or paste held no code.
    @State private var noCode = false
    #if os(iOS) || os(Android)
        @State private var scanning = false
    #endif

    var body: some View {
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
            #if os(iOS) || os(Android)
                Button {
                    scanning = true
                } label: {
                    Label("Scan Code", systemImage: "qrcode.viewfinder")
                }
                .disabled(model.isWorking)
            #endif
            PairingPhotoButton(
                accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil },
                onFound: { fill(from: $0.absoluteString, source: .link) },
                onMiss: { noCode = true },
            )
            .disabled(model.isWorking)
            #if os(iOS)
                // The system's paste control reads the pasteboard without asking first.
                PasteButton(payloadType: String.self) { @Sendable texts in
                    Task { @MainActor in fill(from: texts.first, source: .link) }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
                .disabled(model.isWorking)
            #else
                Button {
                    fill(from: PlatformPasteboard.string, source: .link)
                } label: {
                    Label("Paste Link", systemImage: "doc.on.clipboard")
                }
                .disabled(model.isWorking)
            #endif
        } header: {
            Text("Code")
        } footer: {
            if model.invalidCode || noCode {
                Text(SyncJoinProblem.invalidCode.message)
            } else {
                Text("On a device that has your journal, go to Settings ▸ Sharing ▸ Add a Device to get a code.")
            }
        }
        .listRowBackground(CardBackground())
        #if os(iOS) || os(Android)
            .sheet(isPresented: $scanning) {
                PairingScannerSheet(accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil }) { url in
                    scanning = false
                    fill(from: url.absoluteString, source: .camera)
                }
            }
        #endif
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
