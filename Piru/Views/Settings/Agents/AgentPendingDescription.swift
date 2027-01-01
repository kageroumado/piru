import Foundation

/// A waiting change as the lines its row shows: everything Approve commits.
///
/// A dose shows the doses as staging resolved them when the agent asked (the
/// substance, unit, route, time and meal that are logged), with what the agent
/// wrote beside any value Piru resolved differently, and "Piru's default" on
/// a value the agent left out. Every member of each write's input that is set
/// shows, except `dryRun`, which never reaches a proposal.
///
/// Swift cannot destructure a struct, so the members each case reads are
/// listed in ``logDoseFields``, ``sessionNoteFields`` and ``restockFields``,
/// and a test holds each list to the input's members by reflection: an input
/// that gains a member fails it until the member is shown here.
enum AgentPendingDescription {
    static let logDoseFields: Set = ["substance", "amount", "unit", "route", "time", "meal", "notes", "tags"]
    static let sessionNoteFields: Set = [
        "text", "kind", "timestamp", "shulgin", "mood", "energy", "social", "worked", "descriptors",
    ]
    static let restockFields: Set = ["itemName", "deltaAmount", "unit"]
    /// The member each input has that a proposal never carries.
    static let unshownField = "dryRun"

    static func lines(of action: AgentPendingAction) -> [String] {
        switch action.write {
        case let .logDose(input): doseLines(input, resolved: action.resolvedDoses, askedAt: action.createdAt)
        case let .addSessionNote(input): noteLines(input, askedAt: action.createdAt)
        case let .restockInventory(input): restockLines(input, item: action.resolvedItem)
        }
    }

    // MARK: Dose

    private static func doseLines(_ input: AgentLogDose.Input, resolved: [AgentResolvedDose], askedAt: Date) -> [String] {
        let substance = input.substance
        let amount = input.amount
        let unit = input.unit
        let route = input.route
        let time = input.time
        let meal = input.meal
        let notes = input.notes
        let tags = input.tags

        var lines: [String] = []
        for dose in resolved {
            // What the agent wrote, in the unit it is read in when it named none.
            let asked = amount.map { quantity($0, unit ?? dose.unit) }
            var name = dose.productName.map { "\($0) (\(dose.substance))" } ?? dose.substance
            let names = [dose.substance, dose.productName].compactMap(\.self)
            if !names.contains(where: { $0.caseInsensitiveCompare(substance.trimmed) == .orderedSame }) {
                name += " " + String(localized: "(asked as “\(substance)”)")
            }
            lines.append(String(localized: "Substance: \(name)"))
            if let salt = dose.saltForm { lines.append(String(localized: "Salt form: \(salt)")) }

            var logged = dose.amount.map { quantity($0, dose.unit) } ?? String(localized: "unknown")
            if let asked, asked != logged {
                logged += " " + String(localized: "(asked as \(asked))")
            } else if amount != nil, unit == nil {
                logged += ", " + String(localized: "unit is Piru's default")
            }
            lines.append(String(localized: "Amount: \(logged)"))

            var routeText = String(localized: dose.route.localizedName)
            if let route {
                if route.trimmed.lowercased() != dose.route.rawValue.lowercased() {
                    routeText += " " + String(localized: "(asked as “\(route)”)")
                }
            } else {
                routeText += ", " + String(localized: "Piru's default")
            }
            lines.append(String(localized: "Route: \(routeText)"))

            var timeText = stamp(dose.time)
            if time == nil { timeText += ", " + String(localized: "the moment the agent asked") }
            lines.append(String(localized: "Time: \(timeText)"))

            if let kept = dose.meal {
                lines.append(String(localized: "Stomach: \(kept.label)"))
            } else if let meal {
                let label = MealState(rawValue: meal)?.label ?? meal
                lines.append(String(localized: "Stomach: \(label), not kept: only an oral dose records it"))
            }
        }
        if resolved.isEmpty {
            // Every proposed dose carries its staging; this is the agent's text
            // alone, for a proposal that somehow has none.
            lines.append(String(localized: "Substance: \(substance)"))
            if let amount { lines.append(String(localized: "Amount: \(quantity(amount, unit))")) }
            if let route { lines.append(String(localized: "Route: \(route)")) }
            lines.append(String(localized: "Time: \(stamp(time ?? askedAt))"))
            if let meal { lines.append(String(localized: "Stomach: \(MealState(rawValue: meal)?.label ?? meal)")) }
        }
        if let notes, !notes.isEmpty { lines.append(String(localized: "Note: \(notes)")) }
        if let tags, !tags.isEmpty { lines.append(String(localized: "Tags: \(tags.map { "#" + $0 }.joined(separator: " "))")) }
        return lines
    }

    // MARK: Session note

    private static func noteLines(_ input: AgentAddSessionNote.Input, askedAt: Date) -> [String] {
        let text = input.text
        let kind = input.kind
        let timestamp = input.timestamp
        let shulgin = input.shulgin
        let mood = input.mood
        let energy = input.energy
        let social = input.social
        let worked = input.worked
        let descriptors = input.descriptors

        var lines = [String(localized: "Goes to the session running when you approve, or the latest one.")]
        if let text, !text.isEmpty { lines.append(String(localized: "Note: \(text)")) }
        let isCheckIn = kind == SessionNote.Kind.checkIn.rawValue
        var kindText = isCheckIn ? String(localized: "Check-in") : String(localized: "Observation")
        if kind == nil { kindText += ", " + String(localized: "Piru's default") }
        lines.append(String(localized: "Kind: \(kindText)"))
        var timeText = stamp(timestamp ?? askedAt)
        if timestamp == nil { timeText += ", " + String(localized: "the moment the agent asked") }
        lines.append(String(localized: "Time: \(timeText)"))
        if let shulgin { lines.append(String(localized: "Shulgin rating: \(shulginText(shulgin))")) }
        if let mood { lines.append(String(localized: "Mood: \(signed(mood))")) }
        if let energy { lines.append(String(localized: "Energy: \(signed(energy))")) }
        if let social { lines.append(String(localized: "Social: \(signed(social))")) }
        if let worked { lines.append(String(localized: "Worked: \(workedText(worked))")) }
        if let descriptors, !descriptors.isEmpty {
            lines.append(String(localized: "Effects: \(descriptors.map(effectName).formatted(.list(type: .and)))"))
        }
        return lines
    }

    // MARK: Restock

    /// The item is the one found when the agent asked, which is the one
    /// Approve restocks; the name the agent used follows when it differs.
    private static func restockLines(_ input: AgentRestockInventory.Input, item: AgentResolvedItem?) -> [String] {
        let itemName = input.itemName
        let deltaAmount = input.deltaAmount
        let unit = input.unit

        var name = item?.name ?? itemName
        if let item, item.name.caseInsensitiveCompare(itemName.trimmed) != .orderedSame {
            name += " " + String(localized: "(asked as “\(itemName)”)")
        }
        var amount = "+" + deltaAmount.doseFormatted
        if let shown = unit ?? item?.unit {
            amount += " " + shown
        } else {
            amount += ", " + String(localized: "in the item's own unit")
        }
        return [String(localized: "Item: \(name)"), String(localized: "Add: \(amount)")]
    }

    // MARK: Values

    private static func quantity(_ amount: Double, _ unit: String?) -> String {
        [amount.doseFormatted, unit].compactMap(\.self).joined(separator: " ")
    }

    static func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// −3…+3 with its sign, as the note editor's sliders read.
    static func signed(_ value: Int) -> String {
        value.formatted(.number.sign(strategy: .always(includingZero: false)))
    }

    /// 0 is ±, then one + per step: the Shulgin scale's own notation.
    static func shulginText(_ value: Int) -> String {
        value <= 0 ? "±" : String(repeating: "+", count: min(value, 4))
    }

    static func workedText(_ value: Int) -> String {
        switch value {
        case ..<0: String(localized: "Less than usual")
        case 0: String(localized: "About right")
        default: String(localized: "More than usual")
        }
    }

    /// An effect by its name in the vocabulary, or as the agent wrote it.
    static func effectName(_ token: String) -> String {
        let ontology = SubjectiveEffectOntology.shared
        return (ontology.concept(id: token) ?? ontology.concept(slug: token))?.localizedName ?? token
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
