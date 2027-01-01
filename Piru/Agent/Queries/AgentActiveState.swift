import Foundation
import SwiftData

/// A note on a session as an agent reads it. Built only for a grant that
/// holds the notes scope.
nonisolated struct AgentNoteRow: Codable, Equatable, Sendable {
    let id: UUID
    let time: Date
    /// `observation`, `checkIn` or `summary`.
    let kind: String
    let text: String?
    /// Shulgin rating, 0 to 4.
    let shulgin: Int?
    /// -3 to +3.
    let mood: Int?
    let energy: Int?
    let social: Int?
    /// Whether a medication did its job: -1 less than usual, 0 about right, +1 more.
    let worked: Int?
    /// Subjective effects the note names.
    let descriptors: [String]
    let heartRate: Double?

    static let schema = AgentSchema.object([
        .required("id", .anyString),
        .required("time", .dateTime),
        .required("kind", .oneOf(SessionNote.Kind.allCases.map(\.rawValue))),
        .optional("text", .anyString),
        .optional("shulgin", .anyInteger, "Shulgin rating, 0 (±) to 4 (++++)."),
        .optional("mood", .anyInteger, "-3 to +3."),
        .optional("energy", .anyInteger, "-3 (sedated) to +3 (stimulated)."),
        .optional("social", .anyInteger, "-3 (alone) to +3 (social)."),
        .optional("worked", .anyInteger, "-1 less than usual, 0 about right, +1 more than usual."),
        .required("descriptors", .list(.anyString)),
        .optional("heartRate", .anyNumber, "Beats per minute. Needs the vitals scope."),
    ])

    @MainActor
    init(_ note: SessionNote, vitals: Bool) {
        id = note.id
        time = note.timestamp
        kind = note.kind.rawValue
        text = note.text.trimmingCharacters(in: .whitespacesAndNewlines).agentNonEmpty
        shulgin = note.shulgin
        mood = note.mood
        energy = note.energy
        social = note.social
        worked = note.worked
        descriptors = note.descriptors.map { SubjectiveEffectOntology.shared.name(for: $0) ?? $0 }
        heartRate = vitals ? note.heartRate?.agentValue : nil
    }
}

/// `piru_get_active_state`: what is on board now, where each dose is on its
/// curve, how much of each substance remains, and what interacts.
@MainActor
enum AgentActiveState {
    nonisolated struct Input: Codable, Equatable, Sendable {}

    nonisolated struct ActiveDose: Codable, Equatable, Sendable {
        let dose: AgentDoseRow
        /// `onset`, `comeup`, `peak`, `offset` or `after`; absent when the
        /// substance has no duration data for the route.
        let phase: String?
        /// Modeled effect now, 0 to 1 of the dose's own peak.
        let intensity: Double?
        let nextPhase: String?
        let nextPhaseAt: Date?
        /// When the modeled effect is back at baseline.
        let baselineAt: Date?
    }

    nonisolated struct Elimination: Codable, Equatable, Sendable {
        let substance: String
        let doseCount: Int
        /// `first_order`, `zero_order` or `unknown`.
        let model: String
        let halfLifeMinutes: Double?
        let fractionRemaining: Double?
        let amountRemaining: Double?
        let unit: String?
        /// When half, and 90%, of the amount is modeled as eliminated.
        let halfEliminatedAt: Date?
        let ninetyPercentEliminatedAt: Date?
        let clearedAt: Date?
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let isActive: Bool
        let sessionStart: Date?
        let doses: [ActiveDose]
        let elimination: [Elimination]
        let interactions: AgentInteractionReport
        let notes: [AgentNoteRow]?
    }

    static let outputFields: [AgentSchema.Field] = [
        .required("isActive", .boolean, "Whether any logged dose is still inside its modeled window."),
        .optional("sessionStart", .dateTime),
        .required("doses", .list(.object([
            .required("dose", AgentDoseRow.schema),
            .optional("phase", .oneOf(SessionStateExport.Phase.allCases.map(\.rawValue))),
            .optional("intensity", .number(0 ... 1), "Modeled effect now, as a fraction of this dose's own peak."),
            .optional("nextPhase", .oneOf(SessionStateExport.Phase.allCases.map(\.rawValue))),
            .optional("nextPhaseAt", .dateTime),
            .optional("baselineAt", .dateTime),
        ]))),
        .required("elimination", .list(.object([
            .required("substance", .anyString),
            .required("doseCount", .anyInteger),
            .required("model", .oneOf(["first_order", "zero_order", "unknown"])),
            .optional("halfLifeMinutes", .anyNumber),
            .optional("fractionRemaining", .anyNumber),
            .optional("amountRemaining", .anyNumber),
            .optional("unit", .anyString),
            .optional("halfEliminatedAt", .dateTime),
            .optional("ninetyPercentEliminatedAt", .dateTime),
            .optional("clearedAt", .dateTime),
        ])), "Modeled amount of each substance still in the body."),
        .required("interactions", AgentInteractionReport.schema),
        .optional("notes", .list(AgentNoteRow.schema), "Notes on the running session. Needs the notes scope."),
    ]

    static let tool = AgentTool(
        "piru_get_active_state",
        title: "What is active now",
        description: """
        The doses still inside their modeled window: each one's phase and modeled intensity, the next phase \
        change, modeled elimination per substance, and the interactions among them. Figures are model \
        estimates from the logged doses, not measurements.
        """,
        scopes: [.active],
        input: [],
        output: outputFields,
        run: { (call: AgentCall, _: Input) in run(call) },
    )

    static func run(_ call: AgentCall) -> Output {
        let active = activeEntries(for: call)
        guard !active.isEmpty else {
            _ = call.includesNotes()
            _ = call.includesPlaces()
            return Output(isActive: false, sessionStart: nil, doses: [], elimination: [], interactions: .empty, notes: nil)
        }
        let notes = call.includesNotes()
        let places = call.includesPlaces()
        let colors = (try? call.context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        let export = SessionStateExport.build(from: active, colors: colors, notes: [], now: call.now)
        let states = Dictionary((export?.substances ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let doses = active.sorted { $0.timestamp < $1.timestamp }.map { entry in
            let state = states[entry.id]
            return ActiveDose(
                dose: AgentDoseRow(entry, notes: notes, places: places),
                phase: state?.phase.rawValue,
                intensity: state.map { min(max($0.intensity, 0), 1).agentNumber },
                nextPhase: state?.next?.phase.rawValue,
                nextPhaseAt: state?.next?.at,
                baselineAt: state?.baselineAt,
            )
        }
        return Output(
            isActive: true,
            sessionStart: active.map(\.timestamp).min(),
            doses: doses,
            elimination: (export?.eliminations ?? []).map(elimination),
            interactions: .among(active, at: call.now),
            notes: notes ? sessionNotes(of: active, call: call) : nil,
        )
    }

    /// The doses on board at the call's time. A dose can still be drawing a
    /// curve for ``Substance/maxAcuteTimelineMinutes`` at most, so that span,
    /// cut to the grant's lookback, holds every one of them.
    static func activeEntries(for call: AgentCall, at time: Date? = nil) -> [DoseEntry] {
        let time = time ?? call.now
        let reach = time.addingTimeInterval(-Substance.maxAcuteTimelineMinutes * 60)
        let window = call.window(since: reach, until: min(time, call.now))
        return InteractionChecker.activeEntries(from: call.entries(in: window), at: time)
    }

    private static func sessionNotes(of active: [DoseEntry], call: AgentCall) -> [AgentNoteRow] {
        let vitals = call.includes(.vitals, redacting: .vitals)
        let earliest = call.grant.earliestReadable(at: call.now)
        var seen: Set<UUID> = []
        return active.compactMap(\.session)
            .filter { seen.insert($0.id).inserted }
            .flatMap(\.orderedNotes)
            .filter { note in note.timestamp <= call.now && earliest.map { note.timestamp >= $0 } != false }
            .map { AgentNoteRow($0, vitals: vitals) }
    }

    private static func elimination(_ group: SessionStateExport.EliminationGroup) -> Elimination {
        switch group.model {
        case let .firstOrder(halfLifeMinutes, amountRemaining, fractionRemaining, t50, t90, cleared):
            Elimination(
                substance: group.name, doseCount: group.doseCount, model: "first_order",
                halfLifeMinutes: halfLifeMinutes.agentValue, fractionRemaining: fractionRemaining.agentValue,
                amountRemaining: amountRemaining.agentValue, unit: group.unit.agentNonEmpty,
                halfEliminatedAt: t50, ninetyPercentEliminatedAt: t90, clearedAt: cleared,
            )
        case let .zeroOrder(gramsRemaining, fractionRemaining, t50, t90, modelZero):
            Elimination(
                substance: group.name, doseCount: group.doseCount, model: "zero_order",
                halfLifeMinutes: nil, fractionRemaining: fractionRemaining.agentValue,
                amountRemaining: gramsRemaining.agentValue, unit: "g",
                halfEliminatedAt: t50, ninetyPercentEliminatedAt: t90, clearedAt: modelZero,
            )
        case .unknown:
            Elimination(
                substance: group.name, doseCount: group.doseCount, model: "unknown",
                halfLifeMinutes: nil, fractionRemaining: nil, amountRemaining: nil, unit: nil,
                halfEliminatedAt: nil, ninetyPercentEliminatedAt: nil, clearedAt: nil,
            )
        }
    }
}
