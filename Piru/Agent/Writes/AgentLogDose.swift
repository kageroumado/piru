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
        // What the person sees beside a proposal: every dose whose action
        // overlaps this one's, whatever the grant's lookback.
        let forPerson = report(preview, at: time, against: everyLogged(near: time, call: call) + proposed)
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
        let visible = readable(near: time, call: call)
        let shown = report(preview, at: time, against: visible.entries + proposed)
        if blocksDanger, shown.hasDangerousWarning { throw dangerBlocked }
        // When the lookback hides part of the doses that could interact, the
        // check cannot clear the dose, and a refusal would say an older dose
        // exists: every dose then waits for the person, who sees them all.
        return try await AgentWrites.conclude(
            .logDose(input), call: call, dryRun: input.dryRun ?? false, summary: "Log \(preview.summary)",
            doses: preview.rows, interactions: forPerson, shownInteractions: shown,
            staysForApproval: blocksDanger && visible.truncated,
        )
    }

    static func commit(_ input: Input, call: AgentCall, context: ModelContext, proposedAt: Date) async throws -> AgentWriteReceipt {
        // A dose proposed for "now" is logged at the moment it was proposed.
        let request = try Self.request(from: input, now: proposedAt)
        let preview = try await AgentSimulateDose.preview(request, call: call)
        let time = request.time ?? proposedAt
        // From here to the insert nothing awaits: the check below sees the
        // journal exactly as the dose lands in it.
        try AgentWrites.check(
            .logDose, call: call, time: time, substances: preview.entries.map(\.substance), asOf: proposedAt, checksQuota: false,
        )
        try call.checkpoint()
        // Checked again against what is logged now, an approved proposal
        // among it. A refusal on approval reaches the person alone; a direct
        // write's agent holds the active scope and the check reads what it may.
        if call.grant.writePolicy?.requireDryRunCheck == true {
            let logged = call.isApproval ? everyLogged(near: time, call: call) : readable(near: time, call: call).entries
            if report(preview, at: time, against: logged).hasDangerousWarning { throw dangerBlocked }
        }
        let entries: [DoseEntry]
        do {
            entries = try DoseIntentLogger.insert(preview.staged, for: request, in: context, lock: call.environment.lock)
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

    /// The interaction report of `preview`, taken at `time`, against those of
    /// `entries` whose action overlaps it, whichever came first: one taken
    /// before and still active at `time`, or one taken after while this dose
    /// is still active. The engine's explore policy ranks a pair by its rule
    /// and reads no timing, so the overlap decides and one evaluation serves.
    private static func report(
        _ preview: AgentSimulateDose.Preview, at time: Date, against entries: [DoseEntry],
    ) -> AgentInteractionReport {
        let before = InteractionChecker.activeEntries(from: entries.filter { $0.timestamp <= time }, at: time)
        let after = entries.filter { entry in
            entry.timestamp > time && !InteractionChecker.activeEntries(from: preview.entries, at: entry.timestamp).isEmpty
        }
        return AgentInteractionReport.adding(preview.prospective, to: before + after, at: time)
    }

    /// How far from a dose another can be and still overlap it.
    private static let reach = Substance.maxAcuteTimelineMinutes * 60

    /// Every dose logged within reach of `time` on either side, up to the
    /// call's now at least, whatever the grant's lookback: what the person is
    /// shown or refused on, never the agent.
    private static func everyLogged(near time: Date, call: AgentCall) -> [DoseEntry] {
        let since = time.addingTimeInterval(-reach)
        let until = max(call.now, time.addingTimeInterval(reach))
        return (try? call.context.fetch(FetchDescriptor<DoseEntry>(
            predicate: #Predicate { $0.timestamp >= since && $0.timestamp <= until },
        ))) ?? []
    }

    /// The doses within reach of `time` that the grant may read, up to now,
    /// and whether its lookback cut the reach short.
    private static func readable(near time: Date, call: AgentCall) -> (entries: [DoseEntry], truncated: Bool) {
        let window = call.window(since: time.addingTimeInterval(-reach), until: call.now)
        return (call.entries(in: window), window.truncatedByPolicy)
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
