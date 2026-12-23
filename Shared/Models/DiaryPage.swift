import Foundation
import SwiftData

/// One day of the Diary: how it went, in the person's own answers.
///
/// A day has at most one page, however many meds it held, and the page counts
/// once whether the day went to plan or not. What was taken is never part of
/// it: the page asks how the day was, and reading over the routine counts the
/// same with every dose missed.
@Model
final class DiaryPage {
    /// The journal day it is about, `2026-12-23` in the Gregorian calendar: a
    /// date, not a moment, so it stays the same day in every time zone.
    var dayKey: String = ""
    /// Which life of this record's key it is, counted by sync: it rises when the record is made again
    /// after a deletion, so the new one takes an id of its own (``SyncGenerational``).
    var syncGeneration: Int = 0
    /// When it was first written, which may be a later day.
    var writtenAt: Date = Date.distantPast
    /// Answers from 1 to 5, `nil` for a question that was not answered.
    var starting: Int?
    var focus: Int?
    var energy: Int?
    var mood: Int?
    var appetite: Int?
    var sleep: Int?
    var note: String = ""
    /// Whether the day's routine was read over and is recorded as it happened.
    var routineReviewed: Bool = false

    init(dayKey: String, writtenAt: Date = .now) {
        self.dayKey = dayKey
        self.writtenAt = writtenAt
    }

    /// Whether anything was answered. An empty page counts for nothing.
    var isWritten: Bool {
        routineReviewed || [starting, focus, energy, mood, appetite, sleep].contains { $0 != nil }
            || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
