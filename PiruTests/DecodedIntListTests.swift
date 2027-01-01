import Foundation
import Testing
@testable import Piru

/// A med's JSON-backed lists decode once per stored value, and read whatever
/// value was stored last, by whichever path.
@MainActor
@Suite("DecodedIntList")
struct DecodedIntListTests {
    private func encoded(_ value: [Int]) throws -> Data {
        try JSONEncoder().encode(value)
    }

    @Test
    func `A list written to its bytes directly, as sync and a restore write it, reads back new`() throws {
        let med = DailyDoseItem(substance: "Caffeine", amount: 100, frequencyDays: [2, 4], reminderTimesMinutes: [480])
        med.askAgainOverrideMinutes = [10]
        #expect(med.reminderTimesMinutes == [480])
        #expect(med.frequencyDays == [2, 4])
        #expect(med.askAgainOverrideMinutes == [10])

        med.reminderTimesMinutesData = try encoded([480, 1200])
        med.frequencyDaysData = try encoded([6])
        med.askAgainOverrideData = try encoded([])
        #expect(med.reminderTimesMinutes == [480, 1200])
        #expect(med.frequencyDays == [6])
        #expect(med.askAgainOverrideMinutes == [])

        med.askAgainOverrideData = nil
        med.reminderTimesMinutesData = Data("not json".utf8)
        #expect(med.askAgainOverrideMinutes == nil)
        #expect(med.reminderTimesMinutes.isEmpty)

        med.reminderTimesMinutes = [60]
        #expect(med.reminderTimesMinutes == [60])
    }

    @Test
    func `A routine's follow-ups read the bytes stored last`() throws {
        let routine = DoseRoutine(name: "Morning", timeMinutes: 480)
        routine.followUpMinutes = [15]
        #expect(routine.followUpMinutes == [15])
        routine.followUpMinutesData = try encoded([15, 30])
        #expect(routine.followUpMinutes == [15, 30])
    }
}
