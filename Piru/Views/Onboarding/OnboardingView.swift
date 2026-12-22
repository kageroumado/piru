import SwiftData
import SwiftUI

/// The first run: one question, an example of what the answer looks like, and
/// the first thing logged or set up. Every screen can be left for the Journal,
/// and a permission is asked for only by the button that needs it.
///
/// ``OnboardingFlow`` decides what comes next; the screens draw and report.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var flow = OnboardingFlow()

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
        case .forms: OnboardingFormsScreen()
        case let .pick(kind): OnboardingPickScreen(kind: kind)
        case let .example(subject): OnboardingExampleScreen(subject: subject)
        case let .setup(choice, kind): OnboardingSetupScreen(choice: choice, kind: kind)
        case let .cup(family): OnboardingCupScreen(family: family)
        case let .say(form): OnboardingSpokenScreen(form: form)
        case .logged: OnboardingLoggedScreen()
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
