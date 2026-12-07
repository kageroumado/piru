import SwiftData
import SwiftUI

/// Join with a Code, on the new device: type or scan the code another device shows, tap Join,
/// then compare the three words and the other device's name and confirm here too. Presented from
/// Settings, from a `piru://sync-join` link (which only fills the code), or from the onboarding
/// sync step.
struct SyncJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var model = SyncJoinModel()
    @State private var text: String
    @State private var hasEntries = false
    #if os(iOS)
        @State private var scanning = false
    #endif

    init(code: String? = nil) {
        _text = State(initialValue: code ?? "")
    }

    var body: some View {
        List {
            switch model.phase {
            case .entering, .connecting:
                entry
            case let .confirming(confirmation):
                SyncJoinConfirmSection(confirmation: confirmation, hasEntries: hasEntries, model: model)
            case let .joining(confirmation):
                Section {
                    SyncCheckWords(words: confirmation.words)
                    Label { Text("Joining…") } icon: { ProgressView() }
                } footer: {
                    Text("Waiting for \(confirmation.host.name) to confirm the same words.")
                }
                .listRowBackground(CardBackground())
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
        .task { hasEntries = ((try? modelContext.fetchCount(FetchDescriptor<DoseEntry>())) ?? 0) > 0 }
        .onDisappear { model.cancel() }
        #if os(iOS)
            .sheet(isPresented: $scanning) {
                PairingScannerSheet(accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil }) { url in
                    scanning = false
                    if let code = SyncJoinCode(parsing: url.absoluteString) {
                        text = code.text
                    }
                }
            }
        #endif
    }

    private var entry: some View {
        Section {
            TextField(text: $text, prompt: Text(verbatim: "4 orange tiger lemon")) {
                Text("Code")
            }
            .neverAutocapitalize()
            .autocorrectionDisabled()
            .submitLabel(.join)
            .onSubmit { model.join(text) }
            .disabled(model.isWorking)
            Button {
                model.join(text)
            } label: {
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
                Text("On a device that has your journal, go to Settings ▸ Data & Backup ▸ Add a Device to get a code.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// The new device's own check: the words and the other device's name, and nothing joins until
/// the person taps They Match.
private struct SyncJoinConfirmSection: View {
    let confirmation: SyncJoinConfirmation
    let hasEntries: Bool
    let model: SyncJoinModel

    var body: some View {
        Section {
            SyncCheckWords(words: confirmation.words)
            Button("They Match") { model.match() }
                .frame(maxWidth: .infinity)
            Button("They Don't Match", role: .destructive) { model.decline() }
                .frame(maxWidth: .infinity)
        } header: {
            Text("Join \(confirmation.host.name)'s journal?")
                .font(.headline)
                .textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Check that \(confirmation.host.name) shows these three words.")
                if hasEntries {
                    Text(
                        "This device already has entries. Joining adds them, and everything else in Piru here, to \(confirmation.host.name)'s journal, and its devices get them.",
                    )
                    .foregroundStyle(.primary)
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}
