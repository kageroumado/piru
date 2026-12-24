import SwiftData
import SwiftUI

/// The first run: one question, then straight to My Meds setup, the normal
/// quick log pre-filled, or journal import. Every screen can be left for the
/// Journal, and a permission is asked for only by the button that needs it.
///
/// ``OnboardingFlow`` decides what comes next; the screens draw and report.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var flow: OnboardingFlow

    init() {
        _flow = State(initialValue: OnboardingFlow())
    }

    #if DEBUG
        init(stagedFlow: OnboardingFlow) {
            _flow = State(initialValue: stagedFlow)
        }
    #endif

    var body: some View {
        @Bindable var flow = flow
        @Bindable var arrival = flow.arrival
        NavigationStack(path: $flow.path) {
            OnboardingStartScreen()
                .navigationDestination(for: OnboardingRoute.self) { OnboardingRouteView(route: $0) }
        }
        .environment(flow)
        .tint(Theme.accent)
        .sheetStackPresenter(flow.sheets)
        .backupPassphraseAlert(for: $arrival.lockedBackup) { plaintext in
            Task(name: "Restore a backup opened with a typed key") {
                await arrival.unlocked(plaintext, in: modelContext)
            }
        }
        .libraryOverridesAlert(for: $arrival.libraryOverrides) { agreed in
            Task(name: "Import a file the user agreed to") { await arrival.accept(agreed, in: modelContext) }
        }
        .onChange(of: flow.sheets.sheetStack.isEmpty) { _, isEmpty in
            if isEmpty { arrival.sheetsClosed(in: modelContext) }
        }
        .onChange(of: arrival.arrivals) { flow.path.append(.arrived) }
        .onChange(of: flow.isFinished) { dismiss() }
        .interactiveDismissDisabled()
        .modifier(OnboardingProfileRestorePresenter())
    }
}

private struct OnboardingRouteView: View {
    let route: OnboardingRoute

    var body: some View {
        switch route {
        case let .libraryMode(kinds): OnboardingLibraryModeScreen(selectedKinds: kinds)
        case .forms: OnboardingFormsScreen()
        case let .pick(kind): OnboardingPickScreen(kind: kind)
        case let .setup(choice, kind): OnboardingSetupScreen(choice: choice, kind: kind)
        case .sources: OnboardingSourcesScreen()
        case let .steps(source): OnboardingStepsScreen(source: source)
        case .sync: OnboardingSyncScreen()
        case .arrived: OnboardingArrivedScreen()
        }
    }
}

#Preview {
    OnboardingView()
}
