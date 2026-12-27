import AppIntents
import Foundation
import SwiftData

/// "Save Session Note": writes a note to the current session with no screen,
/// for a shortcut that already has the words or ratings. It saves what the
/// note sheet would: the same fields, the same ranges, the same effect
/// vocabulary, through ``SessionNoteService``. The session is the one the note
/// sheet opens on (``ActiveSessionManager/currentSession(in:)``): the live one,
/// else the latest that holds a dose. ``AddSessionNoteIntent`` stays the
/// action that opens the sheet.
struct SaveSessionNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Session Note"
    static let description = IntentDescription(
        "Saves a note to your current session without opening Piru.",
        categoryName: "Journal",
    )
    // Never `.alwaysAllowed`: a session's notes are health data, and this must
    // not write them from Siri on a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Text")
    var text: String?

    @Parameter(title: "Shulgin Rating", description: "0 (±) to 4 (++++).", inclusiveRange: (0, 4))
    var shulgin: Int?

    @Parameter(title: "Mood", description: "-3 low to +3 high.", inclusiveRange: (-3, 3))
    var mood: Int?

    @Parameter(title: "Energy", description: "-3 sedated to +3 stimulated.", inclusiveRange: (-3, 3))
    var energy: Int?

    @Parameter(title: "Sociability", description: "-3 alone to +3 social.", inclusiveRange: (-3, 3))
    var social: Int?

    @Parameter(title: "Did It Work?", description: "-1 less than usual, 0 about right, +1 more.", inclusiveRange: (-1, 1))
    var worked: Int?

    @Parameter(title: "Effects", description: "Effects by name, as the note sheet lists them: euphoria, nausea, time dilation.")
    var descriptors: [String]?

    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$text) to the current session") {
            \.$shulgin
            \.$mood
            \.$energy
            \.$social
            \.$worked
            \.$descriptors
        }
    }

    // `perform` is nonisolated by inference, and the save reads main-actor
    // state; the framework hops here for an async witness.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let request = Request(
            text: text, shulgin: shulgin, mood: mood, energy: energy, social: social, worked: worked,
            descriptors: descriptors ?? [],
        )
        guard let container = DoseIntentLogger.ownJournal() else { throw Failure.storeUnavailable }
        let note = try Self.save(request, in: container.mainContext)
        let dialog = String(localized: "Saved a note to the session from \(Self.clock(for: note.session?.startDate ?? note.timestamp)).")
        return .result(value: note.id.uuidString, dialog: IntentDialog(LocalizedStringResource(stringLiteral: dialog)))
    }

    private nonisolated enum Limits {
        static let textLength = 4_000
        static let descriptors = 20
        /// The note sheet's mood, energy and sociability sliders.
        static let sevenStep = -3 ... 3
    }

    /// A note as a shortcut describes it.
    struct Request: Equatable {
        var text: String?
        var shulgin: Int?
        var mood: Int?
        var energy: Int?
        var social: Int?
        var worked: Int?
        /// Effects by id, slug, or name in English or the app's language.
        var descriptors: [String] = []
    }

    nonisolated enum Failure: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case empty
        case tooLong
        case outOfRange(field: String, lower: Int, upper: Int)
        case tooManyEffects
        case unknownEffect(String)
        case noSession
        case notEditable
        case storeUnavailable

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .empty: "A note needs text, a rating or an effect."
            case .tooLong: "A note holds at most \(Limits.textLength) characters."
            case let .outOfRange(field, lower, upper): "\(field) takes a whole number from \(lower) to \(upper)."
            case .tooManyEffects: "A note holds at most \(Limits.descriptors) effects."
            case let .unknownEffect(name): "Piru’s effect list has no “\(name)”."
            case .noSession: "There is no session to add a note to yet."
            case .notEditable: "This device can’t add notes to that session."
            case .storeUnavailable: "The journal could not be opened."
            }
        }
    }

    /// Save `request` to the current session of `context`'s journal and
    /// return the note. Nothing is saved while Piru is locked, and nothing
    /// that the note sheet could not have saved.
    @MainActor
    static func save(_ request: Request, in context: ModelContext, lock: AppLockStore = .shared, now: Date = .now) throws -> SessionNote {
        guard DoseIntentLogger.journalIsOpen(lock: lock) else { throw Failure.storeUnavailable }
        let descriptors = try validate(request)
        guard let session = ActiveSessionManager.shared.currentSession(in: context) else { throw Failure.noSession }
        guard let note = SessionNoteService.add(
            to: session,
            timestamp: now,
            text: request.text ?? "",
            shulgin: request.shulgin,
            mood: request.mood,
            energy: request.energy,
            social: request.social,
            worked: request.worked,
            descriptors: descriptors,
        ) else { throw Failure.notEditable }
        try context.save()
        return note
    }

    /// The effect-vocabulary ids of `request`'s effects, once every field is
    /// inside what the note sheet offers: a rating on its scale, text of a
    /// note's length, effects the vocabulary holds, and something to save.
    @MainActor
    static func validate(_ request: Request) throws -> [String] {
        let text = request.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard text.count <= Limits.textLength else { throw Failure.tooLong }
        let scales: [(field: String, value: Int?, levels: [Int])] = [
            (String(localized: "Shulgin Rating"), request.shulgin, Array(ShulginScale.levels)),
            (String(localized: "Mood"), request.mood, Array(Limits.sevenStep)),
            (String(localized: "Energy"), request.energy, Array(Limits.sevenStep)),
            (String(localized: "Sociability"), request.social, Array(Limits.sevenStep)),
            (String(localized: "Did It Work?"), request.worked, WorkedScale.levels),
        ]
        for scale in scales {
            if let value = scale.value, !scale.levels.contains(value), let lower = scale.levels.first, let upper = scale.levels.last {
                throw Failure.outOfRange(field: scale.field, lower: lower, upper: upper)
            }
        }
        let names = request.descriptors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard names.count <= Limits.descriptors else { throw Failure.tooManyEffects }
        var ids: [String] = []
        for name in names {
            guard let concept = concept(named: name) else { throw Failure.unknownEffect(name) }
            if !ids.contains(concept.id) { ids.append(concept.id) }
        }
        let rated = [request.shulgin, request.mood, request.energy, request.social, request.worked].contains { $0 != nil }
        guard !text.isEmpty || rated || !ids.isEmpty else { throw Failure.empty }
        return ids
    }

    /// The vocabulary's concept for `name`: its id, its slug, or its name or
    /// an alias in English or the app's language, compared the way the note
    /// sheet's search compares them. A partial match is no match, so a note
    /// never carries an effect the person did not name.
    @MainActor
    static func concept(named name: String, in ontology: SubjectiveEffectOntology = .shared) -> SubjectiveEffectConcept? {
        if let concept = ontology.concept(id: name) ?? ontology.concept(slug: name) { return concept }
        let wanted = SubjectiveEffectOntology.normalize(name)
        return ontology.search(name, limit: 50).first { hit in
            [hit.concept.name, hit.concept.localizedName, hit.matchedAlias].compactMap(\.self).contains {
                SubjectiveEffectOntology.normalize($0) == wanted
            }
        }?.concept
    }

    /// Today's clock time, or a dated one.
    private static func clock(for date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}
