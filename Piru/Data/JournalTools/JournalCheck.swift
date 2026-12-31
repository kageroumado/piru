import Foundation

/// The tools Journal Tools offers, in the order the screen lists them.
nonisolated enum JournalTool: String, CaseIterable, Identifiable, Hashable, Sendable {
    case removeDuplicates
    case moveSubstance
    case fixUnits
    case shiftTimes
    case splitOut

    var id: String {
        rawValue
    }
}

/// One kind of problem Check Journal counts.
nonisolated struct JournalProblem: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case exactDuplicates
        case nearDuplicates
        case future
        case zeroAmount
        case negativeAmount
        case unusualUnits
        case mixedMicroSigns
        case unresolved
        case overlongSessions
        case emptySessions
    }

    /// One example shown under the count.
    enum Example: Sendable {
        case dose(JournalDose)
        /// A substance spelling and how many doses use it.
        case name(String, count: Int)
        /// A unit a substance was rarely logged in, and how many doses use it.
        case unit(substance: String, unit: String, count: Int)
        /// A session by its first dose and its dose count.
        case session(start: Date, doseCount: Int)
    }

    let kind: Kind
    /// Doses, sessions or substances, by ``kind``.
    let count: Int
    /// Exact duplicates: how many groups the copies fall in.
    var groupCount = 0
    /// At most ``JournalCheck/Constants/examples``.
    let examples: [Example]

    var id: Kind {
        kind
    }

    /// The tool that fixes it, where one does.
    var fix: JournalTool? {
        switch kind {
        case .exactDuplicates, .nearDuplicates, .emptySessions: .removeDuplicates
        case .future: .shiftTimes
        case .unusualUnits, .mixedMicroSigns: .fixUnits
        case .unresolved: .moveSubstance
        case .zeroAmount, .negativeAmount, .overlongSessions: nil
        }
    }
}

/// What Check Journal found: the journal's size and every problem with a count above zero.
nonisolated struct JournalCheckReport: Sendable {
    var entryCount: Int
    var substanceCount: Int
    var sessionCount: Int
    var first: Date?
    var last: Date?
    var problems: [JournalProblem]
}

/// Check Journal: reads a ``JournalSnapshot`` and changes nothing.
nonisolated enum JournalCheck {
    enum Constants {
        /// Examples shown under each count.
        static let examples = 3
        /// A dose this far past now is in the future rather than logged a little ahead.
        static let futureMargin: TimeInterval = 24 * 60 * 60
        /// A unit used by less than this share of a substance's doses is unusual…
        static let rareShare = 0.1
        /// …when the substance's usual unit holds at least this many.
        static let usualUnitFloor = 4
    }

    static func report(_ snapshot: JournalSnapshot, now: Date = .now) -> JournalCheckReport {
        let doses = snapshot.doses
        var problems: [JournalProblem] = []

        let exact = JournalDuplicates.exactGroups(doses, sessionSizes: snapshot.sessionSizes)
        let exactCopies = exact.flatMap(\.copies)
        if !exactCopies.isEmpty {
            problems.append(JournalProblem(
                kind: .exactDuplicates, count: exactCopies.count, groupCount: exact.count,
                examples: exactCopies.prefix(Constants.examples).map(JournalProblem.Example.dose),
            ))
        }
        let removed = Set(exactCopies.map(\.id))
        let near = JournalDuplicates.nearGroups(doses.filter { !removed.contains($0.id) }, sessionSizes: snapshot.sessionSizes)
        let nearCopies = near.flatMap(\.copies)
        if !nearCopies.isEmpty {
            problems.append(JournalProblem(
                kind: .nearDuplicates, count: nearCopies.count, groupCount: near.count,
                examples: nearCopies.prefix(Constants.examples).map(JournalProblem.Example.dose),
            ))
        }

        appendDoses(.future, doses.filter { $0.timestamp > now.addingTimeInterval(Constants.futureMargin) }, to: &problems)
        appendDoses(.zeroAmount, doses.filter { !$0.isUnknownDose && $0.amount == 0 }, to: &problems)
        appendDoses(.negativeAmount, doses.filter { $0.amount < 0 }, to: &problems)

        let rare = unusualUnits(snapshot.substances)
        if !rare.isEmpty {
            problems.append(JournalProblem(
                kind: .unusualUnits, count: rare.reduce(0) { $0 + $1.count },
                examples: rare.prefix(Constants.examples).map { .unit(substance: $0.title, unit: $0.unit, count: $0.count) },
            ))
        }
        let mixed = snapshot.substances.filter(usesBothMicroSigns)
        if !mixed.isEmpty {
            problems.append(JournalProblem(
                kind: .mixedMicroSigns, count: mixed.count,
                examples: mixed.prefix(Constants.examples).map { .name($0.title, count: $0.count) },
            ))
        }

        var unresolvedCounts: [String: Int] = [:]
        for dose in doses where snapshot.unresolvedNames.contains(dose.substance) {
            unresolvedCounts[dose.substance, default: 0] += 1
        }
        let unresolved: [(name: String, count: Int)] = unresolvedCounts
            .map { (name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in lhs.count == rhs.count ? lhs.name < rhs.name : lhs.count > rhs.count }
        if !unresolved.isEmpty {
            problems.append(JournalProblem(
                kind: .unresolved, count: unresolved.count,
                examples: unresolved.prefix(Constants.examples).map { .name($0.name, count: $0.count) },
            ))
        }

        let sessions = snapshot.sessions.values.sorted { $0.start < $1.start }
        appendSessions(.overlongSessions, sessions.filter(\.isOverlong), to: &problems)
        appendSessions(.emptySessions, sessions.filter { $0.doseCount == 0 }, to: &problems)

        return JournalCheckReport(
            entryCount: doses.count,
            substanceCount: snapshot.substances.count,
            sessionCount: snapshot.sessions.count,
            first: doses.first?.timestamp,
            last: doses.last?.timestamp,
            problems: problems,
        )
    }

    /// A substance's units other than its usual one that fewer than 10% of its doses use, when the
    /// usual unit holds 4 doses or more.
    static func unusualUnits(_ substances: [JournalSubstance]) -> [(title: String, unit: String, count: Int)] {
        var result: [(title: String, unit: String, count: Int)] = []
        for substance in substances {
            guard let usual = substance.units.first, usual.count >= Constants.usualUnitFloor else { continue }
            for other in substance.units.dropFirst()
                where Double(other.count) < Double(substance.count) * Constants.rareShare
                && JournalDuplicates.foldedUnit(other.unit) != JournalDuplicates.foldedUnit(usual.unit) {
                result.append((substance.title, other.unit, other.count))
            }
        }
        return result
    }

    /// Whether some of the substance's doses write micrograms with the micro sign (U+00B5) and
    /// some with the Greek mu (U+03BC).
    static func usesBothMicroSigns(_ substance: JournalSubstance) -> Bool {
        let units = substance.units.map(\.unit)
        return units.contains { $0.contains("\u{00B5}") } && units.contains { $0.contains("\u{03BC}") }
    }

    private static func appendDoses(_ kind: JournalProblem.Kind, _ doses: [JournalDose], to problems: inout [JournalProblem]) {
        guard !doses.isEmpty else { return }
        problems.append(JournalProblem(kind: kind, count: doses.count, examples: doses.prefix(Constants.examples).map(JournalProblem.Example.dose)))
    }

    private static func appendSessions(_ kind: JournalProblem.Kind, _ sessions: [JournalSessionInfo], to problems: inout [JournalProblem]) {
        guard !sessions.isEmpty else { return }
        problems.append(JournalProblem(
            kind: kind, count: sessions.count,
            examples: sessions.prefix(Constants.examples).map { .session(start: $0.start, doseCount: $0.doseCount) },
        ))
    }
}
