import Foundation
import SwiftData

/// `piru_simulate_dose`: what the models say about a dose that is not
/// logged. Writes nothing.
@MainActor
enum AgentSimulateDose {
    enum Limits {
        static let nameLength = 120
        static let unitLength = 24
        static let amount = 0.000_001 ... 1_000_000.0
        /// How far from now a simulated dose may be placed.
        static let timeReach: TimeInterval = 7 * 86_400
        /// How many substances a dose may be checked alongside.
        static let withSubstances = 10
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var substance: String
        var amount: Double?
        var unit: String?
        var route: String?
        var atTime: Date?
        var againstActiveSession: Bool?
        var withSubstances: [String]?
        var includeTolerance: Bool?
    }

    nonisolated struct Phases: Codable, Equatable, Sendable {
        let comeupAt: Date
        let peakAt: Date
        let offsetAt: Date
        let afterAt: Date
        let baselineAt: Date
        let totalMinutes: Double
    }

    /// One dose as the journal would hold it, with what the models predict.
    nonisolated struct DoseRow: Codable, Equatable, Sendable {
        let substance: String
        let productName: String?
        let saltForm: String?
        let amount: Double?
        let unit: String
        let route: String
        let time: Date
        let doseTier: String?
        /// Why there is no tier: `amount_unknown`, `no_ladder` or `unit_incompatible`.
        let doseTierUnavailable: String?
        let phases: Phases?
    }

    nonisolated struct ToleranceRow: Codable, Equatable, Sendable {
        let receptorClass: String
        let shiftFactor: Double
        let responseFraction: Double
        let safetyGap: Double?
        let confidence: String
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let doses: [DoseRow]
        let interactions: AgentInteractionReport?
        let tolerance: [ToleranceRow]?
        let truncatedByPolicy: Bool
    }

    static let doseRowSchema = AgentSchema.object([
        .required("substance", .anyString),
        .optional("productName", .anyString),
        .optional("saltForm", .anyString),
        .optional("amount", .anyNumber),
        .required("unit", .anyString),
        .required("route", .anyString),
        .required("time", .dateTime),
        .optional("doseTier", .oneOf(DoseLevel.allCases.map(\.rawValue)), "Where the amount falls on the substance's dose ladder."),
        .optional(
            "doseTierUnavailable", .oneOf(["amount_unknown", "no_ladder", "unit_incompatible"]),
            "Why there is no tier. An amount whose unit the ladder cannot express is left unplaced, never converted by guess.",
        ),
        .optional("phases", .object([
            .required("comeupAt", .dateTime),
            .required("peakAt", .dateTime),
            .required("offsetAt", .dateTime),
            .required("afterAt", .dateTime),
            .required("baselineAt", .dateTime),
            .required("totalMinutes", .anyNumber),
        ]), "Modeled phase changes. Absent when the catalog has no duration for the route."),
    ])

    static let tool = AgentTool(
        "piru_simulate_dose",
        title: "Simulate a dose",
        description: """
        What the models say about a dose without logging it: the substance it resolves to, its dose tier, \
        the modeled phase times, the interactions with what is active (needs the active scope) and with \
        substances named as taken alongside it, and the tolerance state of the receptor classes it acts on \
        (needs the tolerance scope). Model estimates from catalog data and the journal; it describes, it \
        does not advise taking anything.
        """,
        scopes: [.reference],
        input: [
            .required("substance", .text(Limits.nameLength), "A substance or product, by any name the catalog knows."),
            .optional("amount", .number(Limits.amount), "Absent simulates a dose of unknown amount."),
            .optional("unit", .text(Limits.unitLength), "Default: the route's unit."),
            .optional("route", AgentCall.routeSchema, "Default: the substance's usual route."),
            .optional("atTime", .dateTime, "Default now. Within seven days of now."),
            .optional(
                "againstActiveSession", .boolean,
                "Check against the doses active at that time. Default true with the active scope. False checks against withSubstances alone.",
            ),
            .optional(
                "withSubstances", .list(.text(Limits.nameLength), max: Limits.withSubstances),
                "Substances or products taken at the same time as this dose, by any name the catalog knows. The dose is "
                    + "checked against each, as well as or instead of what is active; their interactions with each other "
                    + "are left out. Needs only the reference scope.",
            ),
            .optional("includeTolerance", .boolean, "Include the tolerance state. Default true with the tolerance scope."),
        ],
        output: [
            .required("doses", .list(doseRowSchema), "One row, or one per component of a combination product."),
            .optional(
                "interactions", AgentInteractionReport.schema,
                "With what is active and with withSubstances. Absent when the dose was checked against neither.",
            ),
            .optional("tolerance", .list(.object([
                .required("receptorClass", .anyString),
                .required("shiftFactor", .anyNumber),
                .required("responseFraction", .anyNumber, "Modeled fraction of the naive effect left at a usual dose, before this dose."),
                .optional("safetyGap", .anyNumber),
                .required("confidence", .anyString),
            ])), "The state, before this dose, of the receptor classes it acts on."),
            .required("truncatedByPolicy", .boolean, "The grant's lookback cut what the models could read."),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> Output {
        let time = input.atTime ?? call.now
        guard abs(time.timeIntervalSince(call.now)) <= Limits.timeReach else {
            throw AgentError.invalid("arguments.atTime must be within seven days of now.")
        }
        if input.againstActiveSession == true { try call.require(.active) }
        if input.includeTolerance == true { try call.require(.tolerance) }
        let againstActive = input.againstActiveSession ?? call.has(.active)
        let includeTolerance = input.includeTolerance ?? call.has(.tolerance)

        let request = try DoseIntentLogger.Request(
            name: input.substance, amount: input.amount, unit: input.unit, route: AgentCall.route(named: input.route), time: time,
        )
        let preview = try await preview(request, call: call)
        let companions = try await companions(input.withSubstances, call: call)
        try call.checkpoint()
        var truncated = false

        var interactions: AgentInteractionReport?
        if againstActive || !companions.isEmpty {
            var active: [DoseEntry] = []
            if againstActive {
                active = AgentActiveState.activeEntries(for: call, at: time)
                truncated = truncated || call.redactions.contains(.lookback)
            }
            interactions = .adding(preview.prospective, to: active, alongside: companions, at: time)
        }
        var tolerance: [ToleranceRow]?
        if includeTolerance {
            let names = preview.entries.filter { !$0.route.isLocalOnly }.map(\.substance)
            let engaged = await AgentTolerance.classes(engagedBy: names, at: time, weightKg: call.environment.weightKg(call.container))
            let replay = try await AgentTolerance.replay(for: call, at: time)
            truncated = truncated || replay.truncatedByPolicy
            tolerance = engaged.sorted { $0.key.rawValue < $1.key.rawValue }.map { receptorClass, alone in
                // A class the journal's doses never reached is at its naive state.
                let state = replay.states[receptorClass]
                return ToleranceRow(
                    receptorClass: receptorClass.rawValue,
                    shiftFactor: (state?.shiftFactor ?? 1).agentNumber,
                    responseFraction: (state?.responseFraction ?? 1).agentNumber,
                    safetyGap: state?.safetyGap?.agentValue,
                    confidence: (state ?? alone).confidence.rawValue,
                )
            }
        }
        return Output(doses: preview.rows, interactions: interactions, tolerance: tolerance, truncatedByPolicy: truncated)
    }

    // MARK: Preview

    /// A request staged as the quick-log tray would stage it, with nothing saved.
    struct Preview {
        /// The rows the request stages, as ``DoseIntentLogger/insert(_:for:in:lock:)`` saves them.
        let staged: [StagedDose]
        /// The entries the request would commit. They belong to no context.
        let entries: [DoseEntry]
        let rows: [DoseRow]
        let prospective: [InteractionChecker.ProspectiveDose]
        /// One English line naming the dose.
        let summary: String
    }

    /// Stage `request` and read the models on it. Refused when the catalog
    /// knows no such substance. The catalog must be loaded.
    static func preview(_ request: DoseIntentLogger.Request, call: AgentCall) async throws -> Preview {
        let staged: [StagedDose]
        do {
            staged = try await DoseIntentLogger.stagedDoses(for: request, customs: call.environment.customs())
        } catch {
            throw AgentError.unknownSubstance(request.name)
        }
        let time = request.time ?? call.now
        let entries = staged.map { $0.makeEntry(timestamp: time, tags: request.tags, meal: request.meal) }
        let states = SessionStateExport.build(from: entries, colors: [], notes: [], now: time)?.substances ?? []
        let byID = Dictionary(states.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = entries.map { entry in row(entry, state: byID[entry.id]) }
        let prospective = entries.map { entry in
            InteractionChecker.ProspectiveDose(
                substanceName: entry.substance, amount: entry.isUnknownDose ? nil : entry.amount, unit: entry.unit, route: entry.route,
            )
        }
        let described = rows.map { row in
            let amount = row.amount.map { "\($0.formatted(.number.grouping(.never).locale(Self.english))) \(row.unit) " } ?? "an unknown amount of "
            return "\(amount)\(row.productName ?? row.substance) (\(row.route))"
        }.joined(separator: ", ")
        return Preview(staged: staged, entries: entries, rows: rows, prospective: prospective, summary: "\(described) at \(AgentWrites.stamp(time))")
    }

    private static let english = Locale(identifier: "en_US_POSIX")

    /// The substances `names` stage as, each a dose of unknown amount on its
    /// usual route; a combination product gives one per component. Refused
    /// for a name the catalog does not know. The catalog must be loaded.
    static func companions(_ names: [String]?, call: AgentCall) async throws -> [InteractionChecker.ProspectiveDose] {
        guard let names, !names.isEmpty else { return [] }
        guard names.count <= Limits.withSubstances else {
            throw AgentError.invalid("arguments.withSubstances names at most \(Limits.withSubstances) substances.")
        }
        var doses: [InteractionChecker.ProspectiveDose] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw AgentError.invalid("arguments.withSubstances holds an empty name.") }
            let staged: [StagedDose]
            do {
                staged = try await DoseIntentLogger.stagedDoses(for: .init(name: trimmed), customs: call.environment.customs())
            } catch {
                throw AgentError.unknownSubstance(trimmed)
            }
            doses += staged.map { InteractionChecker.ProspectiveDose(substanceName: $0.substanceName, route: $0.route) }
        }
        return doses
    }

    private static func row(_ entry: DoseEntry, state: SessionStateExport.SubstanceState?) -> DoseRow {
        let substance = SubstanceLibrary.lookup(entry.substance)
        let tier = substance.flatMap { entry.doseLevel(on: $0) }
        var unavailable: String?
        if tier == nil {
            if entry.isUnknownDose {
                unavailable = "amount_unknown"
            } else if substance?.tierLadder(
                for: entry.route, saltForm: entry.saltForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
            ) == nil {
                unavailable = "no_ladder"
            } else {
                unavailable = "unit_incompatible"
            }
        }
        var phases: Phases?
        if let state, state.phaseBoundaries.count == 4 {
            let start = state.doseTimestamp
            let total = state.totalMinutes
            let at = { (fraction: Double) in start.addingTimeInterval(fraction * total * 60) }
            phases = Phases(
                comeupAt: at(state.phaseBoundaries[0]), peakAt: at(state.phaseBoundaries[1]), offsetAt: at(state.phaseBoundaries[2]),
                afterAt: at(state.phaseBoundaries[3]), baselineAt: state.baselineAt, totalMinutes: total.agentNumber,
            )
        }
        return DoseRow(
            substance: substance?.name ?? entry.substance,
            productName: entry.productName,
            saltForm: entry.saltForm,
            amount: entry.isUnknownDose ? nil : entry.amount.agentValue,
            unit: entry.unit,
            route: entry.route.rawValue,
            time: entry.timestamp,
            doseTier: tier?.rawValue,
            doseTierUnavailable: unavailable,
            phases: phases,
        )
    }
}
