import AppIntents
import Foundation
import SwiftData

/// "Open Screen": opens Piru on one of the screens the dock's shortcut slots
/// open, through the same call the slot makes, so it lands on the tab the
/// person pinned for it when there is one.
struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Screen"
    static let description = IntentDescription(
        "Opens Piru on Inventory, Interactions, the Timeline or My Meds.",
        categoryName: "Navigation",
    )
    static let openAppWhenRun = true
    // Never `.alwaysAllowed`: every one of these screens shows health data, and
    // this must not open them from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Screen")
    var screen: DockScreenIntentKind

    init() {}

    init(screen: DockScreenIntentKind) {
        self.screen = screen
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$screen)")
    }

    // `perform` is nonisolated by inference and the navigator is main-actor
    // state; the framework hops here for an async witness.
    @MainActor
    func perform() async throws -> some IntentResult {
        guard let container = DoseIntentLogger.modelContainer else { throw DoseIntentLogger.Failure.storeUnavailable }
        let navigator = AppNavigator.shared
        // A sheet left open would cover the screen the shortcut asked for.
        navigator.dismissAll()
        screen.dockShortcut.perform(navigator: navigator, modelContext: container.mainContext)
        return .result()
    }
}

/// The screens ``OpenScreenIntent`` opens: the dock slots that navigate. A
/// literal dictionary, because the App Intents metadata processor reads the
/// display names from the source.
nonisolated enum DockScreenIntentKind: String, AppEnum {
    case inventory
    case interactions
    case timeline
    case myMeds

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"

    static let caseDisplayRepresentations: [DockScreenIntentKind: DisplayRepresentation] = [
        .inventory: "Inventory",
        .interactions: "Interactions",
        .timeline: "Timeline",
        .myMeds: "My Meds",
    ]

    var dockShortcut: DockShortcut {
        switch self {
        case .inventory: .inventory
        case .interactions: .interactions
        case .timeline: .timeline
        case .myMeds: .myMeds
        }
    }
}
