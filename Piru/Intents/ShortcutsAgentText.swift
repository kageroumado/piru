import Foundation

/// The text a read action returns, made from a tool's structured result. It
/// is English, as every tool result is: the value is for the next step of a
/// shortcut, often a language model, and Siri's spoken line is the localized
/// part. Times are ISO 8601 in the device's time zone. Every line reports what
/// was logged or what a model computed; none advises.
@MainActor
enum ShortcutsAgentText {
    enum Limits {
        /// The longest line any section writes, so one long note or product
        /// name cannot fill a brief.
        static let line = 220
        static let note = 160
    }

    static let disclaimer = AgentMeta.disclaimer

    // MARK: Active state

    static func activeState(_ read: ShortcutsAgent.Read<AgentActiveState.Output>, format: ShortcutsAgentFormat) -> String {
        switch format {
        case .json: read.json.text
        case .summary: activeSummary(read.output)
        case .markdown:
            (["# Piru: active now", "As of \(stamp(read.meta?.generatedAt ?? .now)).", ""]
                + activeLines(read.output, notes: true) + footer()).joined(separator: "\n")
        }
    }

    static func activeSummary(_ output: AgentActiveState.Output) -> String {
        guard output.isActive else { return "Nothing logged is active." }
        let doses = output.doses.map { active in
            var text = dose(active.dose)
            if let phase = active.phase { text += ", \(phase)" }
            if let baseline = active.baselineAt { text += ", back to baseline about \(stamp(baseline))" }
            return text
        }
        var sentences = ["Active: \(doses.joined(separator: "; "))."]
        let warnings = output.interactions.classWarnings
        if !warnings.isEmpty {
            sentences.append(
                "Interaction rules: " + warnings.map { "\($0.severity) for \($0.substanceA) + \($0.substanceB)" }
                    .joined(separator: "; ") + ".",
            )
        }
        if !output.interactions.pkFindings.isEmpty {
            sentences.append("Measured pharmacokinetic findings: \(output.interactions.pkFindings.map(\.pair).joined(separator: "; ")).")
        }
        sentences.append(disclaimer)
        return sentences.joined(separator: " ")
    }

    /// The doses on board, their modeled elimination and their interactions,
    /// as Markdown lines under `##` headings. Notes only when `notes` is set
    /// and the policy sent them.
    static func activeLines(_ output: AgentActiveState.Output, notes: Bool, maxWarnings: Int = .max) -> [String] {
        guard output.isActive else { return ["Nothing logged is inside its modeled window."] }
        var lines = ["## Doses"]
        for active in output.doses {
            var line = "- \(dose(active.dose))"
            if let phase = active.phase {
                line += ": \(phase)"
                if let intensity = active.intensity { line += ", modeled at \(percent(intensity)) of its peak" }
                if let next = active.nextPhase, let at = active.nextPhaseAt { line += "; \(next) from \(stamp(at))" }
                if let baseline = active.baselineAt { line += "; baseline about \(stamp(baseline))" }
            } else {
                line += ": no duration data for this route"
            }
            lines.append(clip(line))
        }
        if !output.elimination.isEmpty {
            lines += ["", "## Modeled elimination"]
            for row in output.elimination {
                var line = "- \(row.substance)"
                if let fraction = row.fractionRemaining { line += ": \(percent(fraction)) remaining" } else { line += ": not modeled" }
                if let halfLife = row.halfLifeMinutes { line += ", half-life \(number(halfLife)) min" }
                if let ninety = row.ninetyPercentEliminatedAt { line += ", 90% eliminated about \(stamp(ninety))" }
                lines.append(clip(line))
            }
        }
        lines += [""] + interactionLines(output.interactions, heading: "## Interactions", maxWarnings: maxWarnings)
        if notes, let rows = output.notes, !rows.isEmpty {
            lines += ["", "## Notes on this session"] + rows.map { "- " + note($0) }
        }
        return lines
    }

    // MARK: Interactions

    /// Class warnings and measured findings, never mixed: a finding carries
    /// its citation and no severity.
    static func interactionLines(_ report: AgentInteractionReport, heading: String, maxWarnings: Int = .max) -> [String] {
        var lines = [heading]
        if report.classWarnings.isEmpty, report.pkFindings.isEmpty {
            lines.append("No interaction rule matches.")
        }
        for warning in report.classWarnings.prefix(maxWarnings) {
            lines.append(clip(
                "- \(warning.severity): \(warning.substanceA) + \(warning.substanceB): \(warning.description)"
                    + (warning.isLowRelevance ? " (unlikely to matter at these doses and times)" : ""),
            ))
        }
        if report.classWarnings.count > maxWarnings {
            lines.append("- and \(report.classWarnings.count - maxWarnings) more")
        }
        for finding in report.pkFindings.prefix(maxWarnings) {
            let effect = finding.labeledEffect ?? finding.mechanism ?? "pharmacokinetic interaction"
            let cite = [finding.source, finding.doi.map { "doi:\($0)" }, finding.pmid.map { "PMID \($0)" }].compactMap(\.self)
            lines.append(clip("- measured: \(finding.pair): \(effect) [\(cite.joined(separator: ", "))]"))
        }
        if !report.substancesWithoutInteractionClass.isEmpty {
            lines.append(clip(
                "No interaction rule covers \(report.substancesWithoutInteractionClass.joined(separator: ", ")): "
                    + "nothing listed for them means nothing is known, not that nothing happens.",
            ))
        }
        return lines
    }

    // MARK: Sessions

    /// The sessions as a summary or Markdown; JSON is the tool's own result.
    static func sessions(
        _ output: AgentRecentSessions.Output, days: Int, notes: Bool, format: ShortcutsAgentFormat, now: Date,
    ) -> String {
        switch format {
        case .summary, .json:
            guard !output.sessions.isEmpty else { return "No sessions in the last \(days) days." }
            let rows = output.sessions.map { session in
                "\(day(session.start)) \(substanceNames(session.doses))"
            }
            return "\(output.sessions.count) sessions in the last \(days) days: \(rows.joined(separator: "; "))."
        case .markdown:
            var lines = ["# Piru: sessions in the last \(days) days", "As of \(stamp(now)).", ""]
            if output.truncatedByPolicy, let start = output.windowStart {
                lines += ["Shortcuts read back to \(stamp(start)) only.", ""]
            }
            lines += sessionLines(output.sessions, notes: notes)
            return (lines + footer()).joined(separator: "\n")
        }
    }

    static func sessionLines(_ sessions: [AgentRecentSessions.SessionRow], notes: Bool) -> [String] {
        guard !sessions.isEmpty else { return ["No sessions in this window."] }
        var lines: [String] = []
        for session in sessions {
            var head = "- \(stamp(session.start))"
            if let title = session.title, notes { head += " “\(title)”" }
            head += ": " + session.doses.map(dose).joined(separator: ", ")
            lines.append(clip(head))
            guard notes else { continue }
            if let summary = session.summary { lines.append(clip("  Summary: \(summary)", Limits.note + 13)) }
            for row in session.notes ?? [] {
                lines.append("  - " + note(row))
            }
        }
        return lines
    }

    // MARK: Tolerance

    static func tolerance(_ read: ShortcutsAgent.Read<AgentTolerance.Output>, format: ShortcutsAgentFormat) -> String {
        switch format {
        case .json:
            return read.json.text
        case .summary:
            guard !read.output.classes.isEmpty else { return "The tolerance model shows no shifted receptor class. \(disclaimer)" }
            let rows = read.output.classes.map {
                "\($0.receptorClass) at \(percent($0.responseFraction)) of the naive response at a usual dose (confidence \($0.confidence))"
            }
            return "Tolerance model: \(rows.joined(separator: "; ")). \(disclaimer)"
        case .markdown:
            let lines = ["# Piru: tolerance model", "As of \(stamp(read.meta?.generatedAt ?? .now)).", ""]
                + toleranceLines(read.output)
            return (lines + footer()).joined(separator: "\n")
        }
    }

    static func toleranceLines(_ output: AgentTolerance.Output, maxClasses: Int = .max) -> [String] {
        var lines: [String] = []
        if output.classes.isEmpty { lines.append("The model shows no shifted receptor class.") }
        for row in output.classes.prefix(maxClasses) {
            var line = "- \(row.receptorClass): \(percent(row.responseFraction)) of the naive response at a usual dose"
            line += " (shift ×\(number(row.shiftFactor)), confidence \(row.confidence))"
            if let gap = row.safetyGap { line += ", safety gap \(number(gap))" }
            if !row.contributors.isEmpty { line += "; from \(row.contributors.joined(separator: ", "))" }
            lines.append(clip(line))
        }
        if output.classes.count > maxClasses { lines.append("- and \(output.classes.count - maxClasses) more classes") }
        if !output.incompleteDataSubstances.isEmpty {
            lines.append(clip("Not modeled for lack of data: \(output.incompleteDataSubstances.joined(separator: ", "))."))
        }
        if output.truncatedByPolicy {
            lines.append("Replayed \(output.replayDays) days of doses: Shortcuts read no further back.")
        }
        return lines
    }

    // MARK: Insights

    static func insights(_ output: AgentUsageInsights.Output, now: Date) -> String {
        var lines = ["# Piru: usage over \(rangeName(output.range))", "As of \(stamp(now)).", ""]
        if output.truncatedByPolicy, let start = output.windowStart {
            lines += ["Shortcuts read back to \(stamp(start)) only.", ""]
        }
        lines += insightLines(output)
        return (lines + footer()).joined(separator: "\n")
    }

    static func insightLines(_ output: AgentUsageInsights.Output, maxSubstances: Int = .max, includeReferences: Bool = true) -> [String] {
        var lines = [
            "\(output.doseCount) doses in \(output.sessionCount) sessions on \(output.activeDays) days; "
                + "\(output.uniqueSubstances) substances; \(number(output.averagePerDay)) doses a day on average.",
        ]
        if !output.topSubstances.isEmpty {
            lines += ["", "## Substances"]
            for row in output.topSubstances.prefix(maxSubstances) {
                var line = "- \(row.substance): \(row.doseCount) doses"
                if let common = row.commonDoses { line += ", \(number(common)) common doses" }
                if let total = row.totalMg { line += ", \(number(total)) mg in total" }
                if row.unknownAmountCount > 0 { line += ", \(row.unknownAmountCount) of unknown amount" }
                line += ", \(number(row.dosesPerWeek)) a week"
                let routes = row.routes.map(\.route).joined(separator: ", ")
                if !routes.isEmpty { line += " (\(routes))" }
                lines.append(clip(line))
            }
            if output.topSubstances.count > maxSubstances {
                lines.append("- and \(output.topSubstances.count - maxSubstances) more")
            }
        }
        if !output.coUsePairs.isEmpty {
            lines += ["", "## Logged on the same days"]
            lines += output.coUsePairs.prefix(maxSubstances).map { clip("- \($0.substanceA) and \($0.substanceB): \($0.days) days") }
        }
        if includeReferences {
            let benzodiazepines = (output.benzodiazepineEquivalents ?? []).compactMap { row -> String? in
                guard let dose = row.doseMg, let diazepam = row.equivalentDiazepamMg else { return row.text.map { "- \(row.substance): \($0)" } }
                return "- \(row.substance): \(number(dose)) mg is about \(number(diazepam)) mg diazepam (\(row.source ?? "uncited"))"
            }
            let opioids = (output.opioidEquivalents ?? []).map { row in
                row.morphineMgPerMg.map { "- \(row.substance): \(number($0)) mg oral morphine per mg (\(row.source))" }
                    ?? "- \(row.substance): no conversion factor (\(row.unconvertibleReason ?? row.convertibility))"
            }
            if !benzodiazepines.isEmpty || !opioids.isEmpty {
                lines += ["", "## Reference equivalences"] + (benzodiazepines + opioids).map { clip($0) }
            }
        }
        if let adherence = output.adherence, !adherence.items.isEmpty {
            lines += ["", "## Scheduled medications"]
            lines += adherence.items.map { clip("- \($0.medication): \($0.taken) of \($0.scheduled) taken") }
        }
        return lines
    }

    // MARK: Substances

    static func substance(_ output: AgentLookupSubstance.Output, route: RouteOfAdministration?) -> String {
        var lines = ["# \(output.displayName ?? output.name)"]
        var facts = ["Category: \(output.category)."]
        if !output.aliases.isEmpty { facts.append("Also called \(output.aliases.joined(separator: ", ")).") }
        if let halfLife = output.halfLifeMinutes {
            var text = "Half-life about \(number(halfLife)) min"
            if let range = output.halfLifeRangeMinutes { text += " (\(number(range.min))–\(number(range.max)) min)" }
            facts.append(text + ".")
        }
        lines.append(facts.joined(separator: " "))
        var routes = output.routes
        if let route {
            let chosen = routes.filter { $0.route == route.rawValue }
            if chosen.isEmpty {
                lines += ["", "The catalog has no \(route.rawValue) data for this substance. Every route it has:"]
            } else {
                routes = chosen
            }
        }
        for row in routes {
            lines += ["", "## \(row.route) (\(row.unit))"]
            if let ladder = row.doseLadder {
                var steps: [String] = []
                if let threshold = ladder.threshold { steps.append("threshold \(number(threshold))") }
                if let light = ladder.light { steps.append("light \(span(light))") }
                if let common = ladder.common { steps.append("common \(span(common))") }
                if let strong = ladder.strong { steps.append("strong \(span(strong))") }
                if let heavy = ladder.heavy { steps.append("heavy \(number(heavy))+") }
                lines.append("Dose ranges its sources state (\(row.doseContext)): \(steps.joined(separator: "; ")).")
            }
            if let duration = row.durationMinutes {
                let phases: [(String, AgentLookupSubstance.Span?)] = [
                    ("onset", duration.onset), ("comeup", duration.comeup), ("peak", duration.peak),
                    ("offset", duration.offset), ("afterglow", duration.afterglow), ("total", duration.total),
                ]
                let text = phases.compactMap { name, value in value.map { "\(name) \(span($0))" } }
                if !text.isEmpty { lines.append("Duration in minutes: \(text.joined(separator: "; ")).") }
            }
        }
        if let pharmacology = output.pharmacology {
            lines += ["", "## Pharmacology"]
            if let summary = pharmacology.summary { lines.append(summary) }
            if !pharmacology.primaryTargets.isEmpty {
                lines.append("Primary targets: \(pharmacology.primaryTargets.joined(separator: ", ")).")
            }
        }
        lines += ["", "---", "A reference from Piru's catalog, not a recommendation to take any amount."]
        return lines.joined(separator: "\n")
    }

    // MARK: Pieces

    static func footer() -> [String] {
        ["", "---", disclaimer]
    }

    static func dose(_ row: AgentDoseRow) -> String {
        let amount = row.amount.map { "\(number($0)) \(row.unit) " } ?? "an unknown amount of "
        return "\(amount)\(row.productName ?? row.substance) (\(row.route)) at \(stamp(row.time))"
    }

    static func note(_ row: AgentNoteRow) -> String {
        var parts: [String] = [stamp(row.time)]
        if let text = row.text { parts.append(clip(text, Limits.note)) }
        let ratings = [
            row.shulgin.map { "Shulgin \($0)" }, row.mood.map { "mood \($0)" }, row.energy.map { "energy \($0)" },
            row.social.map { "social \($0)" }, row.worked.map { "worked \($0)" },
        ].compactMap(\.self)
        if !ratings.isEmpty { parts.append(ratings.joined(separator: ", ")) }
        if !row.descriptors.isEmpty { parts.append(row.descriptors.joined(separator: ", ")) }
        return clip(parts.joined(separator: " · "))
    }

    static func substanceNames(_ doses: [AgentDoseRow]) -> String {
        var seen: Set<String> = []
        return doses.map(\.substance).filter { seen.insert($0).inserted }.joined(separator: ", ")
    }

    static func rangeName(_ range: String) -> String {
        switch range {
        case "7d": "the last 7 days"
        case "30d": "the last 30 days"
        case "90d": "the last 90 days"
        case "1y": "the last year"
        default: "the whole journal"
        }
    }

    /// ISO 8601 in the device's time zone, so a reader sees the person's clock.
    static func stamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current))
    }

    static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0 ... 2)).locale(english))
    }

    static func percent(_ fraction: Double) -> String {
        "\(number(fraction * 100))%"
    }

    static func span(_ span: AgentLookupSubstance.Span) -> String {
        span.min == span.max ? number(span.min) : "\(number(span.min))–\(number(span.max))"
    }

    /// `text` cut to `limit` characters, with an ellipsis where it was cut.
    static func clip(_ text: String, _ limit: Int = Limits.line) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    private static let english = Locale(identifier: "en_US_POSIX")
}
