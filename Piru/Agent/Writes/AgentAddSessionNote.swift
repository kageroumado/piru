import Foundation
import SwiftData

/// `piru_add_session_note`: add a note to the current session. It never
/// touches the session's summary or an earlier note.
@MainActor
enum AgentAddSessionNote {
    private enum Limits {
        static let textLength = 4_000
        static let descriptors = 20
        static let descriptorLength = 80
    }

    private static let kinds = [SessionNote.Kind.observation.rawValue, SessionNote.Kind.checkIn.rawValue]

    nonisolated struct Input: Codable, Equatable, Sendable {
        var text: String?
        var kind: String?
        var timestamp: Date?
        var shulgin: Int?
        var mood: Int?
        var energy: Int?
        var social: Int?
        var worked: Int?
        var descriptors: [String]?
        var dryRun: Bool?
    }

    static let tool = AgentTool(
        "piru_add_session_note",
        title: "Add a session note",
        description: """
        Add a note to the session that is running, or the latest one: free text, ratings, and named \
        subjective effects. Depending on the grant, the note is written at once or held until the person \
        approves it in Piru. Record what the person reports; do not interpret it.
        """,
        scopes: [],
        writes: .addSessionNote,
        input: [
            .optional("text", .text(Limits.textLength)),
            .optional("kind", .oneOf(kinds), "Default observation."),
            .optional("timestamp", .dateTime, "The moment the note describes. Default now."),
            .optional("shulgin", .integer(0 ... 4), "Shulgin rating, 0 (±) to 4 (++++)."),
            .optional("mood", .integer(-3 ... 3)),
            .optional("energy", .integer(-3 ... 3), "-3 sedated to +3 stimulated."),
            .optional("social", .integer(-3 ... 3), "-3 alone to +3 social."),
            .optional("worked", .integer(-1 ... 1), "Whether a medication did its job: -1 less than usual, 0 about right, +1 more."),
            .optional(
                "descriptors", .list(.text(Limits.descriptorLength), max: Limits.descriptors),
                "Subjective effects, each by its id or slug in the effect vocabulary.",
            ),
            AgentWrites.dryRunField,
        ],
        output: AgentWrites.outputFields,
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> AgentWriteOutput {
        let time = input.timestamp ?? call.now
        _ = try concepts(input.descriptors)
        guard hasContent(input) else {
            throw AgentError.invalid("A note needs text, a rating or a descriptor.")
        }
        try AgentWrites.check(.addSessionNote, call: call, time: time)
        guard ActiveSessionManager.shared.currentSession(in: call.context) != nil else {
            throw AgentError.notFound("There is no session to add a note to.")
        }
        return try await AgentWrites.conclude(
            .addSessionNote(input), call: call, dryRun: input.dryRun ?? false,
            summary: "Add a note to the current session at \(AgentWrites.stamp(time))",
        )
    }

    static func commit(_ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date) throws -> AgentWriteReceipt {
        let time = input.timestamp ?? proposedAt
        try AgentWrites.check(.addSessionNote, call: call, time: time, asOf: proposedAt, checksQuota: false)
        guard let session = ActiveSessionManager.shared.currentSession(in: context) else {
            throw AgentError.notFound("There is no session to add a note to.")
        }
        let note = try SessionNoteService.add(
            to: session,
            timestamp: time,
            text: input.text ?? "",
            shulgin: input.shulgin,
            mood: input.mood,
            energy: input.energy,
            social: input.social,
            worked: input.worked,
            descriptors: concepts(input.descriptors),
            kind: input.kind == SessionNote.Kind.checkIn.rawValue ? .checkIn : .observation,
        )
        guard let note else { throw AgentError.notFound("That session cannot take a note from this device.") }
        try context.save()
        return AgentWriteReceipt(
            tool: .addSessionNote, entryIDs: [note.id], summary: "Added a note to the current session at \(AgentWrites.stamp(time))",
        )
    }

    private static func hasContent(_ input: Input) -> Bool {
        input.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || input.shulgin != nil || input.mood != nil || input.energy != nil || input.social != nil || input.worked != nil
            || input.descriptors?.isEmpty == false
    }

    /// The effect-vocabulary ids `names` stand for. A name the vocabulary
    /// does not hold is refused, so a note never carries an invented effect.
    private static func concepts(_ names: [String]?) throws -> [String] {
        try (names ?? []).map { name in
            let ontology = SubjectiveEffectOntology.shared
            guard let concept = ontology.concept(id: name) ?? ontology.concept(slug: name) else {
                throw AgentError.invalid("arguments.descriptors names an effect the vocabulary does not hold.")
            }
            return concept.id
        }
    }
}
