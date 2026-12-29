import Foundation
import SwiftData

/// The questions a Diary page can ask, each answered from 1 to 5.
nonisolated enum DiaryQuestion: String, CaseIterable, Identifiable, Codable {
    case starting
    case focus
    case energy
    case mood
    case appetite
    case sleep

    var id: String {
        rawValue
    }

    static let asked: [DiaryQuestion] = [.focus, .energy, .mood]

    var title: LocalizedStringResource {
        switch self {
        case .starting: "Getting Started"
        case .focus: "Focus"
        case .energy: "Energy"
        case .mood: "Mood"
        case .appetite: "Appetite"
        case .sleep: "Sleep"
        }
    }

    /// What 1 and 5 mean.
    var ends: (low: LocalizedStringResource, high: LocalizedStringResource) {
        switch self {
        case .starting: ("Hard", "Easy")
        case .focus: ("Scattered", "Steady")
        case .energy, .mood, .appetite: ("Low", "High")
        case .sleep: ("Poor", "Good")
        }
    }

    var icon: String {
        switch self {
        case .starting: "figure.walk"
        case .focus: "scope"
        case .energy: "bolt"
        case .mood: "face.smiling"
        case .appetite: "fork.knife"
        case .sleep: "bed.double"
        }
    }

    var path: ReferenceWritableKeyPath<DiaryPage, Int?> {
        switch self {
        case .starting: \.starting
        case .focus: \.focus
        case .energy: \.energy
        case .mood: \.mood
        case .appetite: \.appetite
        case .sleep: \.sleep
        }
    }
}

/// The Diary's rules: which day a page belongs to, how late it can be written,
/// and what the pages add up to.
///
/// A page counts once for its day. Nothing counts for a dose, for a dose on
/// time, or for how many meds there are, and nothing is ever taken back.
nonisolated enum Diary {
    /// How many days back a page can still be written.
    static let lateDays = 7
    static let scale = 1 ... 5
    /// How many days a week someone means to write, or 0 for no goal. Reaching
    /// it earns nothing; missing it says nothing.
    static let goals = [0, 3, 5, 7]
    static let goalKey = "diaryGoal"
    static let goalDefault = 5
    static let questionsKey = "diaryQuestions"

    // MARK: Days

    /// `2026-12-23` for the journal day `date` falls in.
    static func dayKey(
        for date: Date = .now, calendar: Calendar = .current, boundaryHour: Int = Calendar.sessionDayBoundaryHour,
    ) -> String {
        key(ofDay: calendar.journalDay(for: date, boundaryHour: boundaryHour), calendar: calendar)
    }

    /// The key of a calendar day given by any moment in it.
    static func key(ofDay day: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The start of the day a key names, or `nil` for text that is not one.
    static func day(for key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The last `count` days ending today, oldest first.
    static func recentKeys(_ count: Int = 7, now: Date = .now, calendar: Calendar = .current) -> [String] {
        let today = calendar.journalDay(for: now)
        return (0 ..< count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { key(ofDay: $0, calendar: calendar) }
        }
    }

    /// Whether a page for `key` can be written today: this week, and never ahead.
    static func canWrite(_ key: String, now: Date = .now, calendar: Calendar = .current) -> Bool {
        recentKeys(lateDays + 1, now: now, calendar: calendar).contains(key)
    }

    // MARK: Questions

    /// The questions a stored choice names, in the enum's order whatever order
    /// they were switched on in. Names this version does not know are passed over.
    static func questions(in stored: String) -> [DiaryQuestion] {
        let chosen = Set(stored.split(separator: ",").map(String.init))
        return DiaryQuestion.allCases.filter { chosen.contains($0.rawValue) }
    }

    static func stored(_ questions: [DiaryQuestion]) -> String {
        questions.map(\.rawValue).joined(separator: ",")
    }

    static let questionsDefault = stored(DiaryQuestion.asked)
}

/// How far along the wardrobe's track someone is.
nonisolated struct DiaryTrack: Equatable {
    struct Prize: Equatable {
        let id: String
        let pages: Int
        let club: Bool
    }

    /// Days with something written on them.
    let pages: Int
    let isClubOpen: Bool
    /// Pieces earned earlier, which stay whatever happens to a membership.
    let earned: Set<String>

    func isEarned(_ prize: Prize) -> Bool {
        earned.contains(prize.id) || (prize.pages <= pages && (!prize.club || isClubOpen))
    }

    func pagesToGo(_ prize: Prize) -> Int {
        max(0, prize.pages - pages)
    }

    /// What the next page or two leads to. Only what these pages can open: a
    /// visitor's next piece is never a Club one.
    func next(in prizes: [Prize]) -> Prize? {
        prizes.filter { !isEarned($0) && (!$0.club || isClubOpen) }.min { $0.pages < $1.pages }
    }
}

/// Reads and writes pages in the open journal.
@MainActor
enum DiaryPages {
    static func page(for key: String, in context: ModelContext) -> DiaryPage? {
        let descriptor = FetchDescriptor<DiaryPage>(predicate: #Predicate { $0.dayKey == key })
        return try? context.fetch(descriptor).first
    }

    /// Changes the page for a day, starting one if there is none. A day that can
    /// no longer be written, or has not come yet, is left alone unless it
    /// already has a page.
    @discardableResult
    static func write(_ key: String, in context: ModelContext, now: Date = .now, _ change: (DiaryPage) -> Void) -> DiaryPage? {
        if let page = page(for: key, in: context) {
            change(page)
            context.saveOrLog("diary page")
            return page
        }
        guard Diary.canWrite(key, now: now) else { return nil }
        let page = DiaryPage(dayKey: key, writtenAt: now)
        change(page)
        guard page.isWritten else { return nil }
        context.insert(page)
        context.saveOrLog("diary page")
        return page
    }
}

/// Writes and deletes appointments in the open journal.
@MainActor
enum Appointments {
    static func add(daysFromNow days: Int = 14, in context: ModelContext) {
        let date = Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now
        context.insert(Appointment(date: date))
        context.saveOrLog("add appointment")
    }

    static func delete(_ appointment: Appointment, in context: ModelContext) {
        context.delete(appointment)
        context.saveOrLog("delete appointment")
    }

    static func save(in context: ModelContext) {
        context.saveOrLog("appointment")
    }

    static func appendQuestion(_ question: String, to appointment: Appointment, in context: ModelContext) {
        appointment.questions.append(question)
        context.saveOrLog("appointment question")
    }

    static func removeQuestions(at offsets: IndexSet, from appointment: Appointment, in context: ModelContext) {
        for index in offsets.sorted(by: >) where appointment.questions.indices.contains(index) {
            appointment.questions.remove(at: index)
        }
        context.saveOrLog("remove appointment questions")
    }
}
