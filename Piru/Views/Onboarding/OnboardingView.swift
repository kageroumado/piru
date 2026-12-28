import SwiftData
import SwiftUI

/// The first run: one question, then the demo journal on a phone, or My Meds
/// setup, the normal quick log pre-filled, or journal import. Every screen can
/// be left for the Journal, and a permission is asked for only by the button
/// that needs it. After the first run it is My Meds setup alone
/// (``OnboardingCover/setup(_:)``).
///
/// ``OnboardingFlow`` decides what comes next; the screens draw and report.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var flow: OnboardingFlow
    /// The kind the setup cover opens on; `nil` for the first run.
    private let setupKind: LogKind?

    init(_ cover: OnboardingCover = .firstRun) {
        switch cover {
        case .firstRun:
            _flow = State(initialValue: OnboardingFlow())
            setupKind = nil
        case let .setup(kind):
            _flow = State(initialValue: OnboardingFlow(followingUp: FirstRunHandoff.shared.kinds))
            setupKind = kind
        }
    }

    #if DEBUG
        init(stagedFlow: OnboardingFlow) {
            _flow = State(initialValue: stagedFlow)
            setupKind = nil
        }
    #endif

    var body: some View {
        @Bindable var flow = flow
        @Bindable var arrival = flow.arrival
        NavigationStack(path: $flow.path) {
            Group {
                if let setupKind {
                    OnboardingPickScreen(kind: setupKind)
                } else {
                    OnboardingStartScreen()
                }
            }
            .navigationDestination(for: OnboardingRoute.self) { OnboardingRouteView(route: $0) }
        }
        .environment(flow)
        .tint(Theme.accent)
        .sheetStackPresenter(flow.sheets)
        .backupPassphraseAlert(for: $arrival.lockedBackup) { unlocked in
            Task(name: "Restore a backup opened with a typed key") {
                await arrival.unlocked(unlocked, in: modelContext)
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
        case .customize: OnboardingCustomizeScreen()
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
