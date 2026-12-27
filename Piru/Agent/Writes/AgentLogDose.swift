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
        let request = try Self.request(from: input, now: call.now)
        let preview = try await AgentSimulateDose.preview(request, call: call)
        try call.checkpoint()
        let time = request.time ?? call.now
        try AgentWrites.check(.logDose, call: call, time: time, substances: preview.entries.map(\.substance))

        let blocksDanger = call.grant.writePolicy?.requireDryRunCheck == true
        // The grant's waiting proposals count as taken: a pair split across
        // two proposals is checked as the pair it is.
        let proposed = await proposedEntries(of: call)
        try call.checkpoint()
        // What the person sees beside a proposal: every dose active at its time.
        let forPerson = report(preview, at: time, against: everyLogged(around: time, call: call) + proposed)
        guard call.has(.active) else {
            // Without the active scope nothing in the answer may tell what is
            // active: no interaction section, and no refusal for danger. A
            // grant that blocks dangerous doses holds every dose for the
            // person instead, so a dangerous one answers like any other.
            return try await AgentWrites.conclude(
                .logDose(input), call: call, dryRun: input.dryRun ?? false, summary: "Log \(preview.summary)",
                doses: preview.rows, interactions: forPerson, staysForApproval: blocksDanger,
            )
        }
        let shown = report(preview, at: time, against: AgentActiveState.activeEntries(for: call, at: time) + proposed)
        if blocksDanger, shown.hasDangerousWarning { throw dangerBlocked }
        return try await AgentWrites.conclude(
            .logDose(input), call: call, dryRun: input.dryRun ?? false, summary: "Log \(preview.summary)",
            doses: preview.rows, interactions: forPerson, shownInteractions: shown,
        )
    }

    static func commit(_ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date) async throws -> AgentWriteReceipt {
        // A dose proposed for "now" is logged at the moment it was proposed.
        let request = try Self.request(from: input, now: proposedAt)
        let preview = try await AgentSimulateDose.preview(request, call: call)
        let time = request.time ?? proposedAt
        try AgentWrites.check(
            .logDose, call: call, time: time, substances: preview.entries.map(\.substance), asOf: proposedAt, checksQuota: false,
        )
        try call.checkpoint()
        // Checked again as the dose lands, against what is active now: a dose
        // logged since the proposal, an approved proposal among them. A
        // refusal on approval reaches the person alone; on a direct write the
        // agent holds the active scope, and the check reads what it may.
        if call.grant.writePolicy?.requireDryRunCheck == true {
            let active = call.isApproval ? everyLogged(around: time, call: call) : AgentActiveState.activeEntries(for: call, at: time)
            if report(preview, at: time, against: active).hasDangerousWarning { throw dangerBlocked }
        }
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

    private static let dangerBlocked = AgentError(
        code: .dangerousInteractionBlocked,
        message: "The interaction rules rank this dose dangerous with what is active, and this grant does not write such a dose. The person can log it in Piru.",
    )

    /// The interaction report of `preview` at `time` against those of
    /// `entries` active then.
    private static func report(
        _ preview: AgentSimulateDose.Preview, at time: Date, against entries: [DoseEntry],
    ) -> AgentInteractionReport {
        AgentInteractionReport.adding(preview.prospective, to: InteractionChecker.activeEntries(from: entries, at: time), at: time)
    }

    /// The doses logged within a dose's reach of `time`, whatever the grant's
    /// lookback: what the person is shown or refused on, never the agent.
    private static func everyLogged(around time: Date, call: AgentCall) -> [DoseEntry] {
        let reach = time.addingTimeInterval(-Substance.maxAcuteTimelineMinutes * 60)
        let until = min(time, call.now)
        return (try? call.context.fetch(FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= reach && $0.timestamp <= until },
        ))) ?? []
    }

    /// The doses the grant's waiting proposals would log, as entries that
    /// belong to no context. A proposal that no longer stages is left out.
    private static func proposedEntries(of call: AgentCall) async -> [DoseEntry] {
        var entries: [DoseEntry] = []
        for proposal in call.proposedDoses {
            guard let request = try? Self.request(from: proposal.input, now: proposal.proposedAt),
                  let staged = try? await AgentSimulateDose.preview(request, call: call) else { continue }
            entries += staged.entries
        }
        return entries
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
