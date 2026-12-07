import SwiftUI

/// Join with a Code, on the new device: type or scan the code another device shows, compare the
/// three words, and wait for the other device's "They Match". Presented from Settings, from a
/// `piru://sync-join` link, or from the onboarding sync step.
struct SyncJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = SyncJoinModel()
    @State private var text: String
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
                Section {
                    SyncCheckWords(words: confirmation.words)
                } footer: {
                    Text("If \(confirmation.host.name) shows the same three words, tap They Match there.")
                }
                .listRowBackground(CardBackground())
            case .joined:
                SyncJoinOutcomeSection(
                    symbol: "checkmark.circle", title: "Joined",
                    detail: "Your journal is coming over from your other devices.",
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
        .onDisappear { model.cancel() }
        #if os(iOS)
            .sheet(isPresented: $scanning) {
                PairingScannerSheet(accepts: { SyncJoinCode(parsing: $0.absoluteString) != nil }) { url in
                    scanning = false
                    if let code = SyncJoinCode(parsing: url.absoluteString) {
                        text = code.text
                        model.join(code.text)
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
