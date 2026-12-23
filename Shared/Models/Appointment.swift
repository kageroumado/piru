import Foundation
import SwiftData

/// A visit to whoever prescribes: when it is, and what to ask there.
///
/// The last one behind today is where "what changed since my last
/// appointment?" starts counting.
@Model
final class Appointment {
    var id: UUID = UUID()
    var date: Date = Date.distantPast
    /// Who it is with, in the person's own words. May be empty.
    var who: String = ""
    var questions: [String] = []
    var createdAt: Date = Date.distantPast

    init(id: UUID = UUID(), date: Date, who: String = "", questions: [String] = [], createdAt: Date = .now) {
        self.id = id
        self.date = date
        self.who = who
        self.questions = questions
        self.createdAt = createdAt
    }
}
