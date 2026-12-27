import Foundation
import SwiftData

/// `piru_log_dose`: add a dose to the journal, through the same staging and
/// save as the Log Dose shortcut.
@MainActor
enum AgentLogDose {
    private enum Limits {
        static let noteLength = 2_000
        static let tags = 10
        static let tagLength = 40
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var substance: String
        var amount: Double?
        var unit: String?
        var route: String?
        var time: Date?
        var meal: String?
        var notes: String?
        var tags: [String]?
        var dryRun: Bool?
    }

    static let tool = AgentTool(
        "piru_log_dose",
        title: "Log a dose",
        description: """
        Add a dose to the journal. Depending on the grant, the dose is written at once or held until the \
        person approves it in Piru; a held dose is not in the journal. With dryRun, nothing is written and \
        the answer says what would be. Log only a dose the person says they took.
        """,
        scopes: [],
        writes: .logDose,
        input: [
            .required("substance", .text(AgentSimulateDose.Limits.nameLength), "A substance or product, by any name the catalog knows."),
            .optional("amount", .number(AgentSimulateDose.Limits.amount), "Absent logs the dose with its amount unknown."),
            .optional("unit", .text(AgentSimulateDose.Limits.unitLength), "Default: the route's unit."),
            .optional("route", AgentCall.routeSchema, "Default: the substance's usual route."),
            .optional("time", .dateTime, "When it was taken. Default now."),
            .optional("meal", .oneOf(MealState.allCases.map(\.rawValue)), "For an oral dose: the stomach it met."),
            .optional("notes", .text(Limits.noteLength)),
            .optional("tags", .list(.text(Limits.tagLength), max: Limits.tags)),
            AgentWrites.dryRunField,
        ],
        output: AgentWrites.outputFields,
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> AgentWriteOutput {
        let request = try request(from: input, now: call.now)
        let preview = try await AgentSimulateDose.preview(request, call: call)
        try call.checkpoint()
        try AgentWrites.check(.logDose, call: call, time: request.time ?? call.now, substances: preview.entries.map(\.substance))

        let time = request.time ?? call.now
        let interactions = AgentInteractionReport.adding(
            preview.prospective, to: AgentActiveState.activeEntries(for: call, at: time), at: time,
        )
        if call.grant.writePolicy?.requireDryRunCheck == true, interactions.hasDangerousWarning {
            throw AgentError(
                code: .dangerousInteractionBlocked,
                message: "The interaction rules rank this dose dangerous with what is active, and this grant does not write such a dose. The person can log it in Piru.",
            )
        }
        return try await AgentWrites.conclude(
            .logDose(input), call: call, dryRun: input.dryRun ?? false, summary: "Log \(preview.summary)",
            doses: preview.rows, interactions: interactions, shownInteractions: call.has(.active) ? interactions : nil,
        )
    }

    static func commit(_ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date) async throws -> AgentWriteReceipt {
        // A dose proposed for "now" is logged at the moment it was proposed.
        let request = try request(from: input, now: proposedAt)
        let preview = try await AgentSimulateDose.preview(request, call: call)
        try AgentWrites.check(
            .logDose, call: call, time: request.time ?? proposedAt, substances: preview.entries.map(\.substance), asOf: proposedAt,
            checksQuota: false,
        )
        let entries: [DoseEntry]
        do {
            entries = try await DoseIntentLogger.logAll(
                request, in: context, customs: call.environment.customs(), lock: call.environment.lock,
            )
        } catch DoseIntentLogger.Failure.storeUnavailable {
            throw AgentError.journalLocked
        } catch {
            throw AgentError.unknownSubstance(input.substance)
        }
        return AgentWriteReceipt(tool: .logDose, entryIDs: entries.map(\.id), summary: "Logged \(preview.summary)")
    }

    private static func request(from input: Input, now: Date) throws -> DoseIntentLogger.Request {
        try DoseIntentLogger.Request(
            name: input.substance.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: input.amount,
            unit: input.unit,
            route: AgentCall.route(named: input.route),
            time: input.time ?? now,
            meal: input.meal.flatMap(MealState.init(rawValue:)),
            notes: input.notes,
            tags: input.tags ?? [],
        )
    }
}
