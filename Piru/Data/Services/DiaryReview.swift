import Foundation

/// Two stretches of the Diary side by side: what was answered, what the routine
/// held, and which doses changed.
///
/// It counts and sets next to each other. It never says why: the same person,
/// with no control group, cannot tell a new dose from a new job, and the
/// screens that show this say so.
nonisolated struct DiaryReview: Equatable {
    /// How many answers a side needs before the two are compared. Under it one
    /// odd day would be the headline.
    static let minimumAnswers = 4
    /// How far apart two medians have to be, in steps of the scale, to be called
    /// different.
    static let notableStep = 1.0

    struct Day: Equatable {
        let key: String
        let answers: [DiaryQuestion: Int]
        let note: String
    }

    struct Side: Equatable {
        /// By day, oldest first.
        let values: [(key: String, value: Int)]
        let median: Double?

        static func == (lhs: Side, rhs: Side) -> Bool {
            lhs.median == rhs.median && lhs.values.map(\.key) == rhs.values.map(\.key) && lhs.values.map(\.value) == rhs.values.map(\.value)
        }
    }

    enum Change: Equatable {
        case tooFew
        case same
        case higher
        case lower
    }

    struct Row: Equatable, Identifiable {
        let question: DiaryQuestion
        let now: Side
        let before: Side
        let change: Change

        var id: DiaryQuestion {
            question
        }
    }

    struct Routine: Equatable {
        var taken = 0, skipped = 0, missed = 0

        var total: Int {
            taken + skipped + missed
        }
    }

    struct Dose {
        let substance: String
        let amount: Double
        let unit: String
        let key: String
    }

    struct DoseChange: Equatable, Identifiable {
        let substance: String
        let from: String
        let to: String
        /// The first day on the new amount.
        let key: String

        var id: String {
            substance + key
        }
    }

    let now: [String]
    let before: [String]
    let rows: [Row]
    let routineNow: Routine
    let routineBefore: Routine
    let doseChanges: [DoseChange]
    let notes: [Day]

    /// `days` keys ending today, and the same number before them.
    static func spans(days: Int, today: Date = .now, calendar: Calendar = .current) -> (now: [String], before: [String]) {
        let all = Diary.recentKeys(days * 2, now: today, calendar: calendar)
        return (Array(all.suffix(days)), Array(all.prefix(days)))
    }

    init(
        now: [String], before: [String], days: [Day], routine: [(key: String, state: RoutineOccurrence.State)], doses: [Dose],
    ) {
        self.now = now
        self.before = before
        let byKey = Dictionary(days.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        func side(_ keys: [String], _ question: DiaryQuestion) -> Side {
            let values = keys.compactMap { key in byKey[key]?.answers[question].map { (key: key, value: $0) } }
            return Side(values: values, median: FeltPatternsModel.median(values.map { Double($0.value) }))
        }
        rows = DiaryQuestion.allCases.compactMap { question in
            let new = side(now, question), old = side(before, question)
            guard !new.values.isEmpty || !old.values.isEmpty else { return nil }
            return Row(question: question, now: new, before: old, change: Self.change(from: old, to: new))
        }
        func count(_ keys: [String]) -> Routine {
            let wanted = Set(keys)
            return routine.reduce(into: Routine()) { sum, item in
                guard wanted.contains(item.key) else { return }
                switch item.state {
                case .logged: sum.taken += 1
                case .skipped: sum.skipped += 1
                case .missed: sum.missed += 1
                case .pending: break
                }
            }
        }
        routineNow = count(now)
        routineBefore = count(before)
        doseChanges = Self.changes(in: doses, over: Set(before + now))
        notes = now.compactMap { byKey[$0] }.filter { !$0.note.isEmpty }
    }

    static func change(from old: Side, to new: Side) -> Change {
        guard old.values.count >= minimumAnswers, new.values.count >= minimumAnswers, let was = old.median, let isNow = new.median else {
            return .tooFew
        }
        if isNow - was >= notableStep { return .higher }
        if was - isNow >= notableStep { return .lower }
        return .same
    }

    /// Where a med's usual amount moved to another and stayed there for two days
    /// of doses. One different day is a different day, not a change.
    static func changes(in doses: [Dose], over keys: Set<String>) -> [DoseChange] {
        var found: [DoseChange] = []
        for (substance, own) in Dictionary(grouping: doses.filter { keys.contains($0.key) }, by: \.substance) {
            guard Set(own.map(\.unit)).count == 1, let unit = own.first?.unit else { continue }
            let days = Dictionary(grouping: own, by: \.key)
                .map { (key: $0.key, amount: $0.value.map(\.amount).max() ?? 0) }
                .sorted { $0.key < $1.key }
            var usual: Double?
            for (index, day) in days.enumerated() {
                guard let known = usual else {
                    usual = day.amount
                    continue
                }
                guard day.amount != known, index + 1 < days.count, days[index + 1].amount == day.amount else { continue }
                found.append(DoseChange(
                    substance: substance, from: "\(known.doseFormatted) \(unit)", to: "\(day.amount.doseFormatted) \(unit)", key: day.key,
                ))
                usual = day.amount
            }
        }
        return found.sorted { ($0.key, $0.substance) < ($1.key, $1.substance) }
    }
}
