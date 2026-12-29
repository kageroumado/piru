import SwiftUI

/// Launch-time store-health reassurance: when the persistent store can't be
/// opened the app runs in-memory and this surfaces a "your data is safe" alert
/// plus an off-main diagnostics export. Owns all of that churning `@State`.
struct StoreDiagnosticsModifier: ViewModifier {
    @State private var storeLaunch = StoreLaunchState.shared
    @State private var dismissedStoreAlert = false
    @State private var preparingDiagnostics = false
    @State private var diagnosticsFile: DiagnosticsFile?
    @State private var diagnosticsError: String?

    func body(content: Content) -> some View {
        content
            .alert("Your Data Is Safe", isPresented: storeUnavailableAlertBinding) {
                Button("Send Logs to Developer") { prepareDiagnostics() }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Piru couldn't open your journal this time, so it's running with temporary storage. **Nothing has been deleted.** Your doses and sessions are safe on this device and a future update will restore them automatically.\n\nSending diagnostic logs helps fix this faster. They describe the storage issue only, never your dose data.")
            }
            .sheet(item: $diagnosticsFile, onDismiss: cleanupDiagnostics) { file in
                ShareSheet(items: [file.url])
            }
            .alert("Couldn't Prepare Logs", isPresented: diagnosticsErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(diagnosticsError ?? "")
            }
            .accessibilityHidden(preparingDiagnostics)
            .overlay {
                if preparingDiagnostics {
                    ProgressView().controlSize(.large)
                        .padding(Spacing.xxxl)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.container))
                        .accessibilityAddTraits(.isModal)
                }
            }
    }

    private var diagnosticsErrorBinding: Binding<Bool> {
        Binding(get: { diagnosticsError != nil }, set: { if !$0 { diagnosticsError = nil } })
    }

    /// Shows the reassurance alert when the store is unavailable, until dismissed.
    private var storeUnavailableAlertBinding: Binding<Bool> {
        Binding(
            get: { storeLaunch.storeUnavailable && !dismissedStoreAlert },
            set: { if !$0 { dismissedStoreAlert = true } },
        )
    }

    /// Build the diagnostics report off the main actor, then present a share sheet.
    /// On failure, surface an error — never leave the user tapping with no result.
    private func prepareDiagnostics() {
        preparingDiagnostics = true
        Task {
            defer { preparingDiagnostics = false }
            do {
                let url = try await StoreDiagnostics.writeReport()
                diagnosticsFile = DiagnosticsFile(url: url)
            } catch {
                diagnosticsError = error.localizedDescription
            }
        }
    }

    private func cleanupDiagnostics() {
        if let url = diagnosticsFile?.url { try? FileManager.default.removeItem(at: url) }
        diagnosticsFile = nil
    }
}

/// Identifiable wrapper so a generated diagnostics file can drive a `.sheet(item:)`.
private struct DiagnosticsFile: Identifiable {
    let id = UUID()
    let url: URL
}
