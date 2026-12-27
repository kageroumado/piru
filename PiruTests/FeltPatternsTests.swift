import Foundation
import SwiftData
import Testing
@testable import Piru

/// The correlation pass over "did it work?" answers: one variable at a time,
/// and never below the floor where a single bad week would write the headline.
@Suite("FeltPatterns")
@MainActor
struct FeltPatternsTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(
        _ index: Int, hour: Double, amount: Double = 10, unit: String = "mg",
        isWeekend: Bool = false, caffeine: Bool = false, asExpected: Bool,
    ) -> FeltPatternsModel.RatedDay {
        FeltPatternsModel.RatedDay(
            day: Date(timeIntervalSince1970: Double(index) * 86_400),
            substance: "Methylphenidate",
            doseHour: hour,
            amount: amount,
            unit: unit,
            isWeekend: isWeekend,
            hadCaffeineBefore: caffeine,
            wasAsExpected: asExpected,
        )
    }

    @Test
    func `The median is where this person's own days sit`() {
        #expect(FeltPatternsModel.median([1, 2, 3]) == 2)
        #expect(FeltPatternsModel.median([1, 2, 3, 4]) == 2.5)
        #expect(FeltPatternsModel.median([]) == nil)
    }

    @Test
    func `A split under the floor on either side is not reported`() {
        // Four early days and six late ones: the early side is short.
        var rows = (0 ..< 4).map { day($0, hour: 7, asExpected: true) }
        rows += (4 ..< 10).map { day($0, hour: 11, asExpected: false) }
        let splits = FeltPatternsModel.splits(from: rows, calendar: calendar)
        #expect(!splits.contains { $0.variable == .doseHour })
    }

    @Test
    func `A split with enough on both sides reports the counts it saw`() throws {
        var rows = (0 ..< 6).map { day($0, hour: 7, asExpected: true) }
        rows += (6 ..< 12).map { day($0, hour: 11, asExpected: false) }
        let splits = FeltPatternsModel.splits(from: rows, calendar: calendar)
        let hour = try #require(splits.first { $0.variable == .doseHour })
        #expect(hour.low.days == 6)
        #expect(hour.low.asExpected == 6)
        #expect(hour.high.days == 6)
        #expect(hour.high.asExpected == 0)
        #expect(hour.gap == 1)
    }

    @Test
    func `Amounts in different units are never compared`() {
        var rows = (0 ..< 6).map { day($0, hour: 9, amount: 5, unit: "mg", asExpected: true) }
        rows += (6 ..< 12).map { day($0, hour: 9, amount: 20, unit: "µg", asExpected: false) }
        let splits = FeltPatternsModel.splits(from: rows, calendar: calendar)
        #expect(!splits.contains { $0.variable == .amount })
    }

    @Test
    func `Two substances are never mixed into one comparison`() {
        var rows = (0 ..< 6).map { day($0, hour: 7, asExpected: true) }
        rows += (6 ..< 12).map { index -> FeltPatternsModel.RatedDay in
            var row = day(index, hour: 11, asExpected: false)
            row = FeltPatternsModel.RatedDay(
                day: row.day, substance: "Lorazepam", doseHour: row.doseHour,
                amount: row.amount, unit: row.unit, isWeekend: row.isWeekend,
                hadCaffeineBefore: row.hadCaffeineBefore, wasAsExpected: row.wasAsExpected,
            )
            return row
        }
        let splits = FeltPatternsModel.splits(from: rows, calendar: calendar)
        // Each substance has only six days of its own and no second side.
        #expect(splits.isEmpty)
    }

    @Test
    func `A caffeine split reads both sides when both are lived`() throws {
        var rows = (0 ..< 6).map { day($0, hour: 9, caffeine: true, asExpected: false) }
        rows += (6 ..< 12).map { day($0, hour: 9, caffeine: false, asExpected: true) }
        let splits = FeltPatternsModel.splits(from: rows, calendar: calendar)
        let caffeine = try #require(splits.first { $0.variable == .caffeine })
        #expect(caffeine.high.days == 6)
        #expect(caffeine.low.asExpected == 6)
    }

    @Test
    func `Substance progress counts distinct rated days per substance, most rated first`() {
        let rows: [FeltPatternsModel.RatedDay] = [
            // Two rows on day 0 for Methylphenidate (should deduplicate to 1 distinct day)
            day(0, hour: 8, asExpected: true),
            day(0, hour: 12, asExpected: true),
            day(1, hour: 8, asExpected: true),
            day(2, hour: 8, asExpected: false),
            FeltPatternsModel.RatedDay(
                day: Date(timeIntervalSince1970: 0), substance: "Caffeine",
                doseHour: 9, amount: 100, unit: "mg", isWeekend: false,
                hadCaffeineBefore: false, wasAsExpected: true,
            ),
            FeltPatternsModel.RatedDay(
                day: Date(timeIntervalSince1970: 86_400), substance: "Caffeine",
                doseHour: 9, amount: 100, unit: "mg", isWeekend: false,
                hadCaffeineBefore: false, wasAsExpected: true,
            ),
            FeltPatternsModel.RatedDay(
                day: Date(timeIntervalSince1970: 86_400), substance: "Amphetamine",
                doseHour: 9, amount: 10, unit: "mg", isWeekend: false,
                hadCaffeineBefore: false, wasAsExpected: true,
            ),
            FeltPatternsModel.RatedDay(
                day: Date(timeIntervalSince1970: 2 * 86_400), substance: "Amphetamine",
                doseHour: 9, amount: 10, unit: "mg", isWeekend: false,
                hadCaffeineBefore: false, wasAsExpected: true,
            ),
        ]

        let progress = FeltPatternsModel.substanceProgress(from: rows)
        #expect(progress == [
            FeltPatternsModel.SubstanceProgress(substance: "Methylphenidate", ratedDays: 3),
            FeltPatternsModel.SubstanceProgress(substance: "Amphetamine", ratedDays: 2),
            FeltPatternsModel.SubstanceProgress(substance: "Caffeine", ratedDays: 2),
        ])
        #expect(FeltPatternsModel.minimumDaysPerSubstance == FeltPatternsModel.minimumPerSide * 2)
    }

    @Test
    func `Recompute reports top substance progress and what is left before the first comparison`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        // Day 0 has two substances rated; Day 1 has only Methylphenidate.
        let day0DoseA = DoseEntry(substance: "Methylphenidate", amount: 10, unit: "mg", timestamp: base)
        let day0DoseB = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: base.addingTimeInterval(3_600))
        let day1Dose = DoseEntry(substance: "Methylphenidate", amount: 10, unit: "mg", timestamp: base.addingTimeInterval(86_400))
        let session0 = Session(startDate: base)
        let session1 = Session(startDate: day1Dose.timestamp)
        let note0A = SessionNote(timestamp: base.addingTimeInterval(600), worked: 0, session: session0)
        let note0B = SessionNote(timestamp: base.addingTimeInterval(4_200), worked: 1, session: session0)
        let note1 = SessionNote(timestamp: day1Dose.timestamp.addingTimeInterval(600), worked: 0, session: session1)
        context.insert(session0)
        context.insert(session1)
        context.insert(day0DoseA)
        context.insert(day0DoseB)
        context.insert(day1Dose)
        context.insert(note0A)
        context.insert(note0B)
        context.insert(note1)
        day0DoseA.session = session0
        day0DoseB.session = session0
        day1Dose.session = session1
        try context.save()

        let model = FeltPatternsModel()
        model.recompute(
            sessions: [session0, session1], entries: [day0DoseA, day0DoseB, day1Dose],
            calendar: calendar, now: day1Dose.timestamp.addingTimeInterval(3_600),
        )
        #expect(model.isLoaded)
        #expect(model.substanceProgress.count == 2)
        #expect(model.topSubstanceProgress == FeltPatternsModel.SubstanceProgress(substance: "Methylphenidate", ratedDays: 2))
        #expect(model.splits.isEmpty)
        let step = try #require(model.nextStep)
        #expect(step.daysNeeded == FeltPatternsModel.minimumDaysPerSubstance - 2)
        // Both days with Methylphenidate are rated: no session is offered.
        #expect(step.sessionID == nil)
    }

    @Test
    func `A rating counts for the substances the question asked about, not the latest dose`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        // A psychedelic is asked how strong it is, never whether it worked.
        let asked = DoseEntry(substance: "Methylphenidate", amount: 10, unit: "mg", timestamp: base)
        let notAsked = DoseEntry(substance: "2C-B", amount: 15, unit: "mg", timestamp: base.addingTimeInterval(3_600))
        let session = Session(startDate: base)
        let note = SessionNote(timestamp: base.addingTimeInterval(7_200), worked: 0, session: session)
        let unrated = DoseEntry(substance: "Methylphenidate", amount: 10, unit: "mg", timestamp: base.addingTimeInterval(86_400))
        let laterSession = Session(startDate: unrated.timestamp)
        context.insert(session)
        context.insert(laterSession)
        context.insert(asked)
        context.insert(notAsked)
        context.insert(unrated)
        context.insert(note)
        asked.session = session
        notAsked.session = session
        unrated.session = laterSession
        try context.save()

        let days = FeltPatternsModel.ratedDays(
            sessions: [session, laterSession], entries: [asked, notAsked, unrated], calendar: calendar,
        )
        #expect(days.map(\.substance) == ["Methylphenidate"])

        let model = FeltPatternsModel()
        model.recompute(
            sessions: [session, laterSession], entries: [asked, notAsked, unrated],
            calendar: calendar, now: unrated.timestamp.addingTimeInterval(3_600),
        )
        let step = try #require(model.nextStep)
        #expect(step.daysNeeded == FeltPatternsModel.minimumDaysPerSubstance - 1)
        #expect(step.sessionID == laterSession.id)
    }
}
