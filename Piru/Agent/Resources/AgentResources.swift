import Foundation

/// The three documents an agent reads by address: what its grant allows, and
/// two short briefs built from the same handlers the tools run.
@MainActor
enum AgentResources {
    static let capabilitiesURI = "piru://agent/capabilities"
    static let currentBriefURI = "piru://brief/current"
    static let weekBriefURI = "piru://brief/7d"

    static let all: [AgentResource] = [
        AgentResource(
            uri: capabilitiesURI, name: "capabilities", title: "What this grant allows",
            description: "The scopes, lookback, write mode and tools of the calling grant. Reads nothing from the journal.",
            mimeType: "application/json", requiredScopes: [], reader: .grant(capabilities),
        ),
        AgentResource(
            uri: currentBriefURI, name: "brief-current", title: "Active now",
            description: "A short Markdown brief of what is active now: phases, modeled elimination and interactions.",
            mimeType: "text/markdown", requiredScopes: [.active], reader: .journal(currentBrief),
        ),
        AgentResource(
            uri: weekBriefURI, name: "brief-7d", title: "The last seven days",
            description: "A short Markdown brief of the last seven days: counts, substances, sessions and the tolerance model's state.",
            mimeType: "text/markdown", requiredScopes: [.history, .tolerance, .insights], reader: .journal(weekBrief),
        ),
    ]

    // MARK: Capabilities

    nonisolated struct Capabilities: Codable, Equatable, Sendable {
        let grantName: String
        let scopes: [String]
        /// Absent when the grant reads the whole journal.
        let maxLookbackDays: Int?
        let writeMode: String
        let allowedWrites: [String]
        let maxWritesPerDay: Int?
        let maxBackdateHours: Int?
        let answersWhileLocked: Bool
        let expiresAt: Date?
        let tools: [String]
        let resources: [String]
        /// `live`: every answer is read from the journal as it is now.
        let dataSource: String
        let generatedAt: Date
        let modelDisclaimer: String
    }

    static let capabilitiesSchema = AgentSchema.object([
        .required("grantName", .anyString),
        .required("scopes", .list(.oneOf(AgentScope.allCases.map(\.rawValue)))),
        .optional("maxLookbackDays", .anyInteger),
        .required("writeMode", .oneOf(AgentWriteMode.allCases.map(\.rawValue))),
        .required("allowedWrites", .list(.anyString)),
        .optional("maxWritesPerDay", .anyInteger),
        .optional("maxBackdateHours", .anyInteger),
        .required("answersWhileLocked", .boolean),
        .optional("expiresAt", .dateTime),
        .required("tools", .list(.anyString)),
        .required("resources", .list(.anyString)),
        .required("dataSource", .oneOf(["live"])),
        .required("generatedAt", .dateTime),
        .required("modelDisclaimer", .anyString),
    ])

    static func capabilities(_ grant: AgentGrant, at now: Date, registry: AgentToolRegistry) -> AgentResourceContent {
        let writes = grant.writeMode == .disabled ? [] : (grant.writePolicy?.allowedTools ?? [])
        let document = Capabilities(
            grantName: grant.name,
            scopes: grant.scopes.map(\.rawValue).sorted(),
            maxLookbackDays: grant.maxLookbackDays,
            writeMode: grant.writeMode.rawValue,
            allowedWrites: writes.map(AgentWrites.toolName).sorted(),
            maxWritesPerDay: writes.isEmpty ? nil : grant.writePolicy?.maxWritesPerDay,
            maxBackdateHours: writes.isEmpty ? nil : grant.writePolicy?.maxBackdateHours,
            answersWhileLocked: grant.allowWhileLocked,
            expiresAt: grant.expiresAt,
            tools: registry.tools(for: grant).map(\.name),
            resources: registry.resources(for: grant).map(\.uri),
            dataSource: "live",
            generatedAt: now,
            modelDisclaimer: AgentMeta.disclaimer,
        )
        return .json((try? AgentJSON.encoding(document)) ?? .object([:]))
    }

    // MARK: Briefs

    static func currentBrief(_ call: AgentCall) -> AgentResourceContent {
        let state = AgentActiveState.run(call)
        var lines = ["# Piru: active now", "As of \(AgentWrites.stamp(call.now)).", ""]
        guard state.isActive else {
            lines.append("No logged dose is inside its modeled window.")
            return .markdown(lines.joined(separator: "\n"))
        }
        lines.append("## Doses")
        for active in state.doses {
            var line = "- \(describe(active.dose))"
            if let phase = active.phase {
                line += ": \(phase)"
                if let intensity = active.intensity { line += ", modeled intensity \(number(intensity)) of peak" }
                if let next = active.nextPhase, let at = active.nextPhaseAt { line += "; \(next) from \(AgentWrites.stamp(at))" }
                if let baseline = active.baselineAt { line += "; baseline at \(AgentWrites.stamp(baseline))" }
            } else {
                line += ": no duration data for this route"
            }
            lines.append(line)
        }
        if !state.elimination.isEmpty {
            lines += ["", "## Modeled elimination"]
            for row in state.elimination {
                var line = "- \(row.substance)"
                if let fraction = row.fractionRemaining { line += ": \(number(fraction * 100))% remaining" } else { line += ": not modeled" }
                if let halfLife = row.halfLifeMinutes { line += ", half-life \(number(halfLife)) min" }
                if let ninety = row.ninetyPercentEliminatedAt { line += ", 90% eliminated at \(AgentWrites.stamp(ninety))" }
                lines.append(line)
            }
        }
        lines += [""] + interactionLines(state.interactions)
        return .markdown(lines.joined(separator: "\n"))
    }

    static func weekBrief(_ call: AgentCall) async throws -> AgentResourceContent {
        let insights = try await AgentUsageInsights.run(call, AgentUsageInsights.Input(range: "7d"))
        let tolerance = try await AgentTolerance.run(call, AgentTolerance.Input())
        try call.checkpoint()
        let sessions = AgentRecentSessions.run(call, AgentRecentSessions.Input(sinceDays: 7, limit: 10))

        var lines = ["# Piru: the last seven days", "As of \(AgentWrites.stamp(call.now)).", ""]
        if insights.truncatedByPolicy, let start = insights.windowStart {
            lines += ["This grant reads back to \(AgentWrites.stamp(start)) only.", ""]
        }
        lines += [
            "## Counts",
            "\(insights.doseCount) doses in \(insights.sessionCount) sessions on \(insights.activeDays) days; \(insights.uniqueSubstances) substances.",
        ]
        if !insights.topSubstances.isEmpty {
            lines += ["", "## Substances"]
            for row in insights.topSubstances {
                var line = "- \(row.substance): \(row.doseCount) doses"
                if let total = row.totalMg { line += ", \(number(total)) mg in total" }
                if row.unknownAmountCount > 0 { line += ", \(row.unknownAmountCount) of unknown amount" }
                let routes = row.routes.map(\.route).joined(separator: ", ")
                if !routes.isEmpty { line += " (\(routes))" }
                lines.append(line)
            }
        }
        if !insights.coUsePairs.isEmpty {
            lines += ["", "## Logged on the same days"]
            lines += insights.coUsePairs.map { "- \($0.substanceA) and \($0.substanceB): \($0.days) days" }
        }
        if !sessions.sessions.isEmpty {
            lines += ["", "## Sessions"]
            for session in sessions.sessions {
                let names = Array(Set(session.doses.map(\.substance))).sorted().joined(separator: ", ")
                lines.append("- \(AgentWrites.stamp(session.start)): \(session.doses.count) doses (\(names))")
            }
        }
        lines += ["", "## Tolerance (model estimate)"]
        if tolerance.classes.isEmpty {
            lines.append("The model shows no shifted receptor class.")
        }
        for row in tolerance.classes {
            var line = "- \(row.receptorClass): \(number(row.responseFraction * 100))% of the naive response at a usual dose"
            line += ", confidence \(row.confidence)"
            if let gap = row.safetyGap { line += ", safety gap \(number(gap))" }
            if !row.contributors.isEmpty { line += " (\(row.contributors.joined(separator: ", ")))" }
            lines.append(line)
        }
        if !tolerance.incompleteDataSubstances.isEmpty {
            lines.append("Not modeled for lack of data: \(tolerance.incompleteDataSubstances.joined(separator: ", ")).")
        }
        if let adherence = insights.adherence, !adherence.items.isEmpty {
            lines += ["", "## Scheduled medications"]
            lines += adherence.items.map { "- \($0.medication): \($0.taken) of \($0.scheduled) taken" }
        }
        return .markdown(lines.joined(separator: "\n"))
    }

    private static func interactionLines(_ report: AgentInteractionReport) -> [String] {
        var lines = ["## Interactions"]
        if report.classWarnings.isEmpty, report.pkFindings.isEmpty {
            lines.append("No rule matches the active doses.")
        }
        lines += report.classWarnings.map { warning in
            "- \(warning.severity): \(warning.substanceA) + \(warning.substanceB): \(warning.description)"
                + (warning.isLowRelevance ? " (low relevance at these doses and times)" : "")
        }
        lines += report.pkFindings.map { finding in
            "- measured: \(finding.pair): \(finding.labeledEffect ?? finding.mechanism ?? "pharmacokinetic interaction") [\(finding.source)]"
        }
        if !report.substancesWithoutInteractionClass.isEmpty {
            lines.append("No interaction rule covers: \(report.substancesWithoutInteractionClass.joined(separator: ", ")).")
        }
        return lines
    }

    private static func describe(_ dose: AgentDoseRow) -> String {
        let amount = dose.amount.map { "\(number($0)) \(dose.unit) " } ?? "an unknown amount of "
        return "\(amount)\(dose.productName ?? dose.substance) (\(dose.route)) at \(AgentWrites.stamp(dose.time))"
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
