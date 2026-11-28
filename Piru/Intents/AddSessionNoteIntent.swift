import AppIntents
import Foundation
import SwiftData

/// "Add Session Note": opens Piru on the note sheet of the most recent
/// session, the way the dock's Add Note and Add Summary slots do. A summary
/// opens the one the session has, or a new one.
struct AddSessionNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Session Note"
    static let description = IntentDescription(
        "Opens Piru on a new note, or the summary, of your most recent session.",
        categoryName: "Journal",
    )
    static let openAppWhenRun = true
    // Never `.alwaysAllowed`: a session's notes are health data, and this must
    // not open them from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Kind", default: .note)
    var kind: SessionNoteIntentKind

    init() {}

    init(kind: SessionNoteIntentKind) {
        self.kind = kind
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$kind) to the latest session")
    }

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case noSession
        case storeUnavailable

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noSession: "There is no session to add a note to yet."
            case .storeUnavailable: "The journal could not be opened."
            }
        }
    }

    // `perform` is nonisolated by inference and the navigator is main-actor
    // state; the framework hops here for an async witness.
    @MainActor
    func perform() async throws -> some IntentResult {
        guard let container = DoseIntentLogger.modelContainer else { throw Failure.storeUnavailable }
        let navigator = AppNavigator.shared
        // A note sheet already open keeps what is typed in it.
        if case .sessionNoteEditor? = navigator.sheetStack.last { return .result() }
        guard navigator.presentNoteEditorOnCurrentSession(summary: kind == .summary, in: container.mainContext) else {
            throw Failure.noSession
        }
        return .result()
    }
}

/// What ``AddSessionNoteIntent`` opens. A literal dictionary, because the App
/// Intents metadata processor reads the display names from the source.
nonisolated enum SessionNoteIntentKind: String, AppEnum {
    case note
    case summary

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Note Kind"

    static let caseDisplayRepresentations: [SessionNoteIntentKind: DisplayRepresentation] = [
        .note: "Note",
        .summary: "Summary",
    ]
}
