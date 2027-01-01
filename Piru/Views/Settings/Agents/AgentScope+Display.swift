import Foundation

/// What a scope lets an agent read, in the person's words.
extension AgentScope {
    /// The scopes a grant reads by default, in the order the screens list them.
    static let journalScopes: [AgentScope] = [.reference, .active, .history, .tolerance, .insights, .inventory]
    /// The scopes that reach what a person typed, measured or where they were:
    /// listed apart, and off until turned on.
    static let privateScopes: [AgentScope] = [.notes, .vitals, .locations]

    var title: LocalizedStringResource {
        switch self {
        case .reference: "Substance Info"
        case .active: "What's Active Now"
        case .history: "Your History"
        case .tolerance: "Tolerance"
        case .insights: "Insights"
        case .notes: "Notes"
        case .inventory: "Stock & Routine"
        case .vitals: "Vitals"
        case .locations: "Places"
        }
    }

    /// One line under the title. History's names the lookback (``historyDetail(lookbackDays:)``).
    var detail: LocalizedStringResource {
        switch self {
        case .reference: "The substance catalog and its interaction rules. Nothing from your journal."
        case .active: "Doses still acting, their phases, and how they interact."
        case .history: "Past sessions and doses."
        case .tolerance: "Your tolerance estimate for each kind of substance."
        case .insights: "Usage summaries and how your routine was kept."
        case .notes: "Everything you typed: notes, summaries, effects and tags."
        case .inventory: "What you have on hand and your meds schedule."
        case .vitals: "Heart rate and body weight."
        case .locations: "Where each dose was logged."
        }
    }

    /// The short name a list of scopes joins.
    var shortName: LocalizedStringResource {
        switch self {
        case .reference: "substance info"
        case .active: "active now"
        case .history: "history"
        case .tolerance: "tolerance"
        case .insights: "insights"
        case .notes: "notes"
        case .inventory: "stock"
        case .vitals: "vitals"
        case .locations: "places"
        }
    }

    var systemImage: String {
        switch self {
        case .reference: "books.vertical"
        case .active: "waveform.path.ecg"
        case .history: "clock.arrow.circlepath"
        case .tolerance: "chart.line.uptrend.xyaxis"
        case .insights: "chart.bar"
        case .notes: "note.text"
        case .inventory: "shippingbox"
        case .vitals: "heart"
        case .locations: "mappin.and.ellipse"
        }
    }

    /// "Your history, up to 30 days back", or "Your whole history".
    static func historyDetail(lookbackDays: Int?) -> String {
        guard let days = lookbackDays else { return String(localized: "Your whole history.") }
        return String(inflecting: "Your history, up to ^[\(days) day](inflect: true) back.")
    }

    /// "active now, history, notes", in the screens' order.
    static func summary(of scopes: Set<AgentScope>) -> String {
        let ordered = (journalScopes + privateScopes).filter(scopes.contains)
        guard !ordered.isEmpty else { return String(localized: "Reads nothing") }
        return ordered.map { String(localized: $0.shortName) }.formatted(.list(type: .and))
    }
}

/// How far back a grant may read: the choices the pickers offer.
enum AgentLookback {
    /// `nil` is all time.
    static let choices: [Int?] = [7, 30, 90, 365, nil]

    /// The choices, with `current` among them when a grant holds another value.
    static func choices(including current: Int?) -> [Int?] {
        guard let current, !choices.contains(current) else { return choices }
        return (choices.compactMap(\.self) + [current]).sorted().map(Optional.some) + [nil]
    }

    static func label(_ days: Int?) -> String {
        switch days {
        case nil: String(localized: "All Time")
        case 365: String(localized: "1 Year")
        case let days?: String(inflecting: "^[\(days) Day](inflect: true)")
        }
    }
}

extension AgentWriteMode {
    var title: LocalizedStringResource {
        switch self {
        case .disabled: "Can't Write"
        case .stageAndConfirm: "Asks Each Time"
        case .direct: "Writes Within Limits"
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .disabled: "This agent only reads."
        case .stageAndConfirm: "Each change waits in Piru until you approve it. Nothing is written before that."
        case .direct: "Changes are written at once, within the limits below."
        }
    }
}

extension AgentWriteTool {
    /// The switch that allows the write.
    var permissionTitle: LocalizedStringResource {
        switch self {
        case .logDose: "Log Doses"
        case .addSessionNote: "Add Session Notes"
        case .restockInventory: "Restock Inventory"
        }
    }

    /// What a waiting change of this kind is, as its row's title.
    var actionTitle: LocalizedStringResource {
        switch self {
        case .logDose: "Log a Dose"
        case .addSessionNote: "Add a Note"
        case .restockInventory: "Restock"
        }
    }

    var systemImage: String {
        switch self {
        case .logDose: "pills"
        case .addSessionNote: "square.and.pencil"
        case .restockInventory: "shippingbox"
        }
    }
}

/// Apple's Shortcuts app, as AI & Agents names it: a section header, a page title and a caller in the activity log.
enum AgentShortcutsApp {
    /// Keyed apart from the bare "Shortcuts", which names the Mac toolbar's quick-log menu and is translated as that.
    static let name = LocalizedStringResource(
        "agents.shortcutsApp", defaultValue: "Shortcuts", comment: "AI & Agents: Apple's Shortcuts app, as a section header, a page title and a caller in the activity log",
    )
}
