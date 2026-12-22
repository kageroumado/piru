import Foundation

/// Every section the Usage screen can show. The raw value is what the user's
/// layout persists, so a case keeps its name once it has shipped.
///
/// A new section is a case here with its ``group``, ``title`` and
/// ``question``, its statistic in ``UsageInsights`` when it has one, and an arm
/// in `UsageSectionView`.
nonisolated enum UsageSectionID: String, CaseIterable, Identifiable, Sendable {
    case overview
    case activity
    case weekClock
    case hourRows
    case daySpan
    case timeline
    case trends
    case gaps
    case runs
    case firsts
    case classMix
    case doseLevels
    case amounts
    case dayDoses
    case routes
    case coUse
    case order
    case dayStack
    case sessions
    case felt
    case heart
    case tags
    case meals
    case places
    case sites

    var id: String {
        rawValue
    }

    var group: UsageSectionGroup {
        switch self {
        case .overview: .summary
        case .activity, .weekClock, .hourRows, .daySpan: .when
        case .timeline, .trends, .gaps, .runs, .firsts, .classMix: .howOften
        case .doseLevels, .amounts, .dayDoses, .routes: .howMuch
        case .coUse, .order, .dayStack: .together
        case .sessions, .felt, .heart: .sessions
        case .tags, .meals, .places, .sites: .context
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .overview: "Overview"
        case .activity: "Activity"
        case .weekClock: "Hour by weekday"
        case .hourRows: "Hours by substance"
        case .daySpan: "First and last dose"
        case .timeline: "Substance timeline"
        case .trends: "Substance trends"
        case .gaps: "Time between"
        case .runs: "Days in a row"
        case .firsts: "First logged"
        case .classMix: "Classes over time"
        case .doseLevels: "Dose levels"
        case .amounts: "Amounts"
        case .dayDoses: "Doses in a day"
        case .routes: "Most logged"
        case .coUse: "Used together"
        case .order: "What comes first"
        case .dayStack: "Substances in a day"
        case .sessions: "Sessions"
        case .felt: "How sessions felt"
        case .heart: "Heart rate after a dose"
        case .tags: "Tags"
        case .meals: "With food"
        case .places: "Places"
        case .sites: "Injection sites"
        }
    }

    /// What the section answers, in the user's words: the line under its name
    /// in Edit Sections.
    var question: LocalizedStringResource {
        switch self {
        case .overview: "Entries, substances and the daily average"
        case .activity: "Which days and hours held entries"
        case .weekClock: "Which hours of which weekdays"
        case .hourRows: "The hours each substance is logged at"
        case .daySpan: "When a day with a substance starts and ends"
        case .timeline: "When each substance was in use"
        case .trends: "How often each substance is logged, over time"
        case .gaps: "The breaks between uses, and the one running now"
        case .runs: "The longest stretch of consecutive days"
        case .firsts: "When each substance entered the journal"
        case .classMix: "How the mix of classes shifts"
        case .doseLevels: "Where doses sit on each substance's ladder"
        case .amounts: "The amounts actually taken"
        case .dayDoses: "How many doses in a day, and the wait between"
        case .routes: "The most-logged substances and their routes"
        case .coUse: "Which substances share a day"
        case .order: "Which of a pair is taken first"
        case .dayStack: "How many substances share a day"
        case .sessions: "How long sessions run"
        case .felt: "Check-in mood and energy by hours in"
        case .heart: "How heart rate moves after a dose"
        case .tags: "The tags doses carry"
        case .meals: "Doses on an empty stomach or with a meal"
        case .places: "Where doses were logged"
        case .sites: "Which injection sites were used"
        }
    }

    /// What a range has to hold before the section draws, as Edit Sections
    /// says it of a section left off the screen. The figures are the
    /// thresholds in ``UsageAnalytics``; a section any entry fills has none.
    var requirement: LocalizedStringResource? {
        switch self {
        case .overview, .activity, .weekClock, .trends, .routes: nil
        case .hourRows: "Needs 2 substances with 5 entries each"
        case .daySpan: "Needs a substance logged on 5 days"
        case .timeline: "Needs 2 substances and a range of 7 days"
        case .gaps: "Needs a substance logged on 4 days"
        case .runs: "Needs a substance logged 3 days in a row"
        case .firsts: "Needs a substance first logged in this range"
        case .classMix: "Needs entries in 2 classes"
        case .doseLevels: "Needs a dose of a substance with known dose levels"
        case .amounts: "Needs 5 doses of a substance with an amount"
        case .dayDoses: "Needs a substance logged twice a day on 3 days"
        case .coUse: "Needs 2 substances logged on the same day"
        case .order: "Needs 2 substances logged within 6 hours of each other on 5 days"
        case .dayStack: "Needs 7 days with entries"
        case .sessions: "Needs 5 sessions"
        case .felt: "Needs 6 check-ins rating mood or energy after one substance"
        case .heart: "Needs Apple Health heart rate around 5 doses of a substance"
        case .tags: "Needs 5 entries with a tag"
        case .meals: "Needs 5 entries with a meal state"
        case .places: "Needs 5 entries with a place"
        case .sites: "Needs 5 entries with an injection site"
        }
    }

    /// The order a fresh layout shows sections in: by group, then as declared.
    static let defaultOrder: [UsageSectionID] = UsageSectionGroup.allCases.flatMap { group in
        allCases.filter { $0.group == group }
    }
}

/// What a section is about. Groups keep their order on the screen; sections
/// are reordered inside their group.
nonisolated enum UsageSectionGroup: String, CaseIterable, Identifiable, Sendable {
    case summary
    case when
    case howOften
    case howMuch
    case together
    case sessions
    case context

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .summary: "Summary"
        case .when: "When"
        case .howOften: "How often"
        case .howMuch: "How much"
        case .together: "Combinations"
        case .sessions: "Sessions"
        case .context: "Logged with"
        }
    }
}

/// The user's arrangement of the Usage screen: the order of its sections and
/// the ones hidden.
nonisolated struct UsageLayout: Equatable, Sendable {
    /// Every section, in the order the user keeps them.
    var order: [UsageSectionID]
    var hidden: Set<UsageSectionID>

    static let `default` = UsageLayout(order: UsageSectionID.defaultOrder, hidden: [])

    init(order: [UsageSectionID], hidden: Set<UsageSectionID>) {
        self.order = order
        self.hidden = hidden
    }

    /// The layout a stored one describes. A raw value this build doesn't know
    /// is skipped, and a section the stored order lacks (one a later build
    /// added) takes its default place: after the section that precedes it in
    /// ``UsageSectionID/defaultOrder``.
    init(order storedOrder: [String], hidden storedHidden: [String]) {
        var order: [UsageSectionID] = []
        var seen: Set<UsageSectionID> = []
        for id in storedOrder.compactMap(UsageSectionID.init(rawValue:)) where seen.insert(id).inserted {
            order.append(id)
        }
        for (position, id) in UsageSectionID.defaultOrder.enumerated() where !seen.contains(id) {
            let predecessor = UsageSectionID.defaultOrder[..<position].last { seen.contains($0) }
            if let predecessor, let index = order.firstIndex(of: predecessor) {
                order.insert(id, at: index + 1)
            } else {
                order.insert(id, at: 0)
            }
            seen.insert(id)
        }
        self.order = order
        hidden = Set(storedHidden.compactMap(UsageSectionID.init(rawValue:)))
    }

    /// The preset whose sections are exactly the ones shown, whatever their order.
    var preset: UsagePreset? {
        UsagePreset.allCases.first { $0.hidden == hidden }
    }

    /// The shown sections of `group`, in the user's order.
    func shown(in group: UsageSectionGroup) -> [UsageSectionID] {
        order.filter { $0.group == group && !hidden.contains($0) }
    }

    /// Every section of `group`, hidden ones included, in the user's order.
    func sections(in group: UsageSectionGroup) -> [UsageSectionID] {
        order.filter { $0.group == group }
    }

    /// Every shown section.
    var shown: Set<UsageSectionID> {
        Set(order).subtracting(hidden)
    }

    /// Reorders `group`'s sections as a list move does, leaving the others in place.
    mutating func move(in group: UsageSectionGroup, fromOffsets source: IndexSet, toOffset destination: Int) {
        var members = sections(in: group)
        let moved = source.sorted().map { members[$0] }
        let insertion = destination - source.count { $0 < destination }
        members.removeAll { moved.contains($0) }
        members.insert(contentsOf: moved, at: min(max(insertion, 0), members.count))
        var iterator = members.makeIterator()
        order = order.map { $0.group == group ? (iterator.next() ?? $0) : $0 }
    }
}

/// A one-tap choice of which sections show, by the kind of journal it suits.
/// A preset sets what is hidden and leaves the user's order alone.
nonisolated enum UsagePreset: String, CaseIterable, Identifiable, Sendable {
    case everything
    case dailyMeds
    case sessions

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .everything: "Everything"
        case .dailyMeds: "Daily meds"
        case .sessions: "Sessions"
        }
    }

    /// What the preset is about: the line under its name in Edit Sections.
    var summary: LocalizedStringResource {
        switch self {
        case .everything: "Every section the journal can fill"
        case .dailyMeds: "Timing, days in a row, breaks, amounts and food"
        case .sessions: "Combinations, order, length, mood and heart rate"
        }
    }

    var shown: Set<UsageSectionID> {
        switch self {
        case .everything:
            Set(UsageSectionID.allCases)
        case .dailyMeds:
            [
                .overview, .activity, .weekClock, .daySpan, .timeline, .gaps, .runs,
                .amounts, .dayDoses, .routes, .heart, .meals, .sites,
            ]
        case .sessions:
            [
                .overview, .activity, .weekClock, .trends, .gaps, .firsts, .classMix,
                .doseLevels, .amounts, .routes, .coUse, .order, .dayStack,
                .sessions, .felt, .heart, .tags, .places,
            ]
        }
    }

    var hidden: Set<UsageSectionID> {
        Set(UsageSectionID.allCases).subtracting(shown)
    }
}
