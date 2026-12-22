import Foundation
import Testing
@testable import Piru

/// The statistics behind the Usage sections that read the journal index, and
/// the layout that orders and hides them.
///
/// Every statistic is a pure `static` over explicit inputs: no container, no
/// substance database.
@MainActor
@Suite("UsageInsights")
struct UsageInsightsTests {
    /// Fixed UTC gregorian calendar, Sunday-first. June 1, 2026 is a Monday.
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private var now: Date {
        date(6, 30)
    }

    /// A time in 2026.
    private func date(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2_026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func dose(
        _ substance: Int = 0,
        molecule: Int? = nil,
        category: Int = 0,
        at timestamp: Date,
        amount: Double? = nil,
        unit: Int? = nil,
        level: Int? = nil,
        session: Int? = nil,
        background: Bool = false,
        context: UsageEntryContext = .none,
    ) -> UsageEntrySnapshot {
        UsageEntrySnapshot(
            substanceIndex: substance, moleculeIndex: molecule, categoryIndex: category, routeIndex: 0,
            doseLevelIndex: level, timestamp: timestamp, amount: amount, unitIndex: unit,
            sessionIndex: session, isBackground: background, context: context,
        )
    }

    /// The last 30 days of a journal: May 31 is journal day 0, June `d` is day `d`.
    private func insights(
        _ wanted: Set<UsageSectionID>,
        _ entries: [UsageEntrySnapshot],
        notes: [UsageNoteSnapshot] = [],
        labels: UsageJournalLabels = UsageJournalLabels(),
        leftOut: Set<Int> = [],
    ) -> UsageInsights {
        UsageAnalytics.insights(
            wanted,
            journal: UsageJournalSnapshot(entries: entries, substances: [], notes: notes, labels: labels),
            range: .thirtyDays, calendar: utc, now: now, leftOut: leftOut, boundaryHour: 4,
        )
    }

    // MARK: - The index

    @Test
    func `A dose after midnight belongs to the night before`() throws {
        let index = UsageJournalIndex(
            sorted: [dose(at: date(6, 10, 2))],
            bounds: UsageAnalytics.bounds(for: .thirtyDays, entries: [], now: now),
            leftOut: [], calendar: utc, boundaryHour: 4,
        )
        let entry = try #require(index.entries.first)

        #expect(index.firstDay == date(5, 31, 0))
        #expect(index.dayCount == 31)
        #expect(entry.day == 9)
        #expect(entry.clock == 22)
        #expect(entry.weekday == 3) // Tuesday, June 9
    }

    @Test
    func `Only the sections asked for are computed`() {
        let result = insights([.gaps], [dose(at: date(6, 1))])

        #expect(result.gaps != nil)
        #expect(result.weekClock == nil)
        #expect(result.timeline == nil)
        #expect(result.sessions == nil)
    }

    // MARK: - When

    @Test
    func `Hour by weekday files a dose under its journal day and clock hour`() throws {
        let clock = try #require(insights(
            [.weekClock],
            [dose(at: date(6, 10, 2)), dose(1, category: 5, at: date(6, 10, 2))],
            leftOut: [5],
        ).weekClock)

        #expect(clock.rowWeekdays == [1, 2, 3, 4, 5, 6, 7])
        #expect(clock.firstHour == 4)
        // Tuesday's row, 22 hours after 4 AM.
        #expect(clock.total.count(row: 2, hour: 22) == 1)
        #expect(clock.total.rowCount(2) == 1)
        // The left-out class is counted only under its own pill.
        #expect(clock.grid(category: 5).count(row: 2, hour: 22) == 1)
        #expect(clock.occurrences.reduce(0, +) == 21)
    }

    @Test
    func `Hours by substance needs five entries of a substance`() throws {
        let entries = (1 ... 5).map { dose(0, at: date(6, $0, 9)) } + (1 ... 4).map { dose(1, at: date(6, $0, 20)) }
        let hours = try #require(insights([.hourRows], entries).hourRows)

        #expect(hours.rows.map(\.substanceIndex) == [0])
        #expect(hours.rows[0].counts[5] == 5)
        #expect(hours.rows[0].peakHour == 5)
    }

    @Test
    func `First and last dose reads each day's span on the journal clock`() throws {
        let entries = (1 ... 5).flatMap { [dose(at: date(6, $0, 9)), dose(at: date(6, $0, 21))] }
        let spans = try #require(insights([.daySpan], entries).daySpans)
        let span = try #require(spans.bySubstance[0])

        #expect(spans.selectable == [0])
        #expect(span.days.count == 5)
        #expect(span.typicalFirst == 5)
        #expect(span.typicalLast == 17)
        #expect(span.multiDoseDays == 5)
        #expect(span.hasSpan)
    }

    // MARK: - How often

    @Test
    func `Days of use become stretches, breaks and the break running now`() throws {
        let days = [1, 2, 3, 10, 20]
        let result = insights([.timeline, .gaps, .runs], days.map { dose(0, at: date(6, $0)) } + [28, 29, 30].map { dose(1, at: date(6, $0, 9)) })

        let row = try #require(result.timeline?.rows.first { $0.substanceIndex == 0 })
        #expect(row.runs == [1 ... 3, 10 ... 10, 20 ... 20])
        #expect(row.dayCount == 5)

        let gap = try #require(result.gaps?.first)
        #expect(result.gaps?.count == 1) // three days of use are too few
        #expect(gap.gaps == [1, 1, 7, 10])
        #expect(gap.typicalGap == 4)
        #expect(gap.longestGap == 10)
        #expect(gap.sinceLast == 10)

        let runs = try #require(result.runs)
        #expect(runs.map(\.substanceIndex) == [0, 1])
        #expect(runs[0].longest == 3)
        #expect(runs[0].longestEnd == 3)
        #expect(!runs[0].isRunning)
        #expect(runs[1].current == 3)
        #expect(runs[1].isRunning)
    }

    @Test
    func `First logged names a molecule whose first entry falls in the range`() throws {
        let firsts = try #require(insights([.firsts], [
            dose(0, at: date(5, 1)),
            dose(0, at: date(6, 5)),
            dose(1, at: date(6, 7)),
            dose(2, molecule: 1, at: date(6, 9)),
        ]).firsts)

        #expect(firsts.map(\.substanceIndex) == [1])
        #expect(firsts.first?.date == date(6, 7))
    }

    @Test
    func `Classes over time ranks the classes by entries`() throws {
        let mix = try #require(insights([.classMix], [
            dose(0, category: 2, at: date(6, 1)),
            dose(0, category: 2, at: date(6, 2)),
            dose(0, category: 2, at: date(6, 20)),
            dose(1, category: 7, at: date(6, 2)),
        ]).classMix)

        #expect(mix.categories == [2, 7])
        #expect(!mix.hasCommonDoses)
        #expect(mix.buckets.reduce(0) { $0 + $1.counts.values.reduce(0, +) } == 4)
    }

    // MARK: - How much

    @Test
    func `Amounts read masses in the unit most were logged in`() throws {
        let labels = UsageJournalLabels(units: [
            UsageUnit(symbol: "mg", milligrams: 1), UsageUnit(symbol: "g", milligrams: 1_000),
            UsageUnit(symbol: "mL", milligrams: nil),
        ])
        let entries = (1 ... 4).map { dose(at: date(6, $0), amount: 100, unit: 0) }
            + [dose(at: date(6, 5), amount: 0.2, unit: 1)]
            + [dose(at: date(6, 6), amount: 5, unit: 2), dose(at: date(6, 7), amount: 5, unit: 2)]
        let amounts = try #require(insights([.amounts], entries, labels: labels).amounts)
        let profile = try #require(amounts.bySubstance[0])

        #expect(profile.unitIndex == 0)
        #expect(profile.count == 5)
        #expect(profile.typical == 100)
        #expect(profile.high == 200)
        #expect(profile.bins.reduce(0) { $0 + $1.count } == 5)
        #expect(profile.bins.first?.count == 4)
        #expect(!profile.overflows)
    }

    @Test
    func `One outsized amount is held in the last bin`() {
        var doses: [(value: Double, level: Int?)] = (10 ... 29).map { (Double($0), nil) }
        doses.append((1_000, nil))
        let profile = UsageAnalytics.amountProfile(substance: 0, unit: 0, doses: doses)

        #expect(profile.overflows)
        #expect(profile.bins.reduce(0) { $0 + $1.count } == 21)
        #expect((profile.bins.last?.lower ?? 0) < 30)
    }

    @Test
    func `Doses in a day splits days by count and bins the waits`() throws {
        var entries: [UsageEntrySnapshot] = []
        for day in 1 ... 3 {
            entries += [dose(at: date(6, day, 9)), dose(at: date(6, day, 13))]
        }
        entries += [dose(at: date(6, 3, 17)), dose(at: date(6, 4, 9)), dose(at: date(6, 5, 9))]
        let doses = try #require(insights([.dayDoses], entries.sorted { $0.timestamp < $1.timestamp }).dayDoses)
        let profile = try #require(doses.bySubstance[0])

        #expect(profile.daySplit == [2, 2, 1, 0])
        #expect(profile.typicalPerDay == 2)
        #expect(profile.typicalWaitMinutes == 240)
        #expect(profile.waitBins[8] == 4)
    }

    // MARK: - Together

    @Test
    func `What comes first finds a pair that keeps its order`() throws {
        var entries: [UsageEntrySnapshot] = []
        for day in 1 ... 5 {
            entries += [
                dose(0, at: date(6, day, 9)), dose(1, at: date(6, day, 10, 30)),
                // Two products of one molecule: a redose, never a pair.
                dose(2, molecule: 9, at: date(6, day, 11)), dose(3, molecule: 9, at: date(6, day, 12)),
            ]
        }
        let pairs = try #require(insights([.order], entries).order)
        let pair = try #require(pairs.first { $0.firstIndex == 0 && $0.secondIndex == 1 })

        #expect(pair.days == 5)
        #expect(pair.orderedDays == 5)
        #expect(pair.typicalLagMinutes == 90)
        #expect(!pairs.contains { $0.firstIndex == 2 && $0.secondIndex == 3 })
    }

    @Test
    func `Substances in a day counts molecules per day`() throws {
        let entries = [dose(0, at: date(6, 1, 9)), dose(1, at: date(6, 1, 10)), dose(2, at: date(6, 1, 11))]
            + (2 ... 7).map { dose(0, at: date(6, $0, 9)) }
        let result = insights([.dayStack], entries)
        let stack = try #require(result.dayStack)

        #expect(stack.counts[0] == 6)
        #expect(stack.counts[2] == 1)
        #expect(stack.typical == 1)
        #expect(stack.most == 3)
        #expect(stack.mostDay == 1)
        #expect(result.fills(.dayStack))
    }

    // MARK: - Sessions

    @Test
    func `Sessions are counted by length, routines left out`() throws {
        let stats = try #require(insights([.sessions], [
            dose(at: date(6, 1, 20), session: 0), dose(at: date(6, 1, 21), session: 0),
            dose(at: date(6, 2, 20), session: 1),
            dose(at: date(6, 3, 8), session: 2, background: true),
            dose(at: date(6, 4, 10), session: 3), dose(at: date(6, 4, 23, 30), session: 3),
            dose(at: date(6, 5, 12)),
        ]).sessions)

        #expect(stats.count == 3)
        #expect(stats.buckets == [1, 0, 1, 0, 0, 1])
        #expect(stats.typicalMinutes == 435)
        #expect(stats.typicalDoses == 2)
        #expect(stats.longestMinutes == 810)
        #expect(stats.longestStart == date(6, 4, 10))
    }

    @Test
    func `Check-ins are read by hours after a substance's first dose`() throws {
        func note(_ minutes: Double, mood: Int? = nil, energy: Int? = nil, shulgin: Int? = nil) -> UsageNoteSnapshot {
            UsageNoteSnapshot(
                sessionIndex: 0, timestamp: date(6, 1, 20).addingTimeInterval(minutes * 60),
                mood: mood, energy: energy, shulgin: shulgin,
            )
        }
        let felt = try #require(insights(
            [.felt],
            [dose(0, at: date(6, 1, 20), session: 0), dose(1, at: date(6, 1, 20), session: 0, background: true)],
            notes: [
                note(-30, mood: -3), // before the dose
                note(10, mood: 1), note(40, mood: 3, shulgin: 2),
                note(70, mood: 2), note(100, mood: 2, shulgin: 3),
                note(130, energy: 1), note(160, energy: 3),
            ],
        ).felt)
        let profile = try #require(felt.bySubstance[0])

        #expect(felt.selectable == [0]) // a Quiet med is never the subject
        #expect(profile.checkIns == 6)
        #expect(profile.mood.map(\.hour) == [0, 1])
        #expect(profile.mood.map(\.mean) == [2, 2])
        #expect(profile.energy.map(\.hour) == [2])
        #expect(profile.energy.first?.mean == 2)
        #expect(profile.shulgin == [0, 0, 0, 1, 0])
    }

    @Test
    func `Heart rate keeps clean readings and drops confounded ones`() {
        func samples(around at: Date) -> [HeartRateSample] {
            [(-5.0, 60.0), (10, 70), (20, 80), (30, 75)].map {
                HeartRateSample(date: at.addingTimeInterval($0.0 * 60), bpm: $0.1)
            }
        }
        func window(_ substance: String, at: Date, comeUp: Double? = nil) -> HRDoseWindow {
            HRDoseWindow(id: UUID(), at: at, substance: substance, peakEndMinutes: nil, comeUpEndMinutes: comeUp)
        }
        var doses: [(window: HRDoseWindow, substanceIndex: Int)] = []
        var series: [HeartRateSample] = []
        for day in 1 ... 5 {
            doses.append((window("A", at: date(6, day, 20)), 0))
            series += samples(around: date(6, day, 20))
        }
        // B is still coming up when C is taken: C has no reading of its own.
        doses.append((window("B", at: date(6, 10, 20), comeUp: 120), 1))
        doses.append((window("C", at: date(6, 10, 20, 30)), 2))
        series += samples(around: date(6, 10, 20, 30))

        let readings = UsageAnalytics.heartReadings(doses: doses, samples: series)
        let rows = UsageAnalytics.heartRows(readings)

        #expect(readings.count(where: { $0.substanceIndex == 0 }) == 5)
        #expect(!readings.contains { $0.substanceIndex == 2 })
        #expect(rows.map(\.substanceIndex) == [0])
        #expect(rows.first?.deltas == [20, 20, 20, 20, 20])
        #expect(rows.first?.typical == 20)
    }

    // MARK: - Logged with

    @Test
    func `Labels count the entries that carry them`() throws {
        let result = insights([.tags, .meals], [
            dose(at: date(6, 1), context: UsageEntryContext(meal: 0, tags: [0, 1])),
            dose(at: date(6, 2), context: UsageEntryContext(tags: [0])),
            dose(at: date(6, 3)),
        ])
        let tags = try #require(result.tags)

        #expect(tags.labeled == 2)
        #expect(tags.items.map(\.labelIndex) == [0, 1])
        #expect(tags.items.map(\.count) == [2, 1])
        #expect(result.meals?.labeled == 1)
        #expect(!result.fills(.tags)) // two labeled entries are too few to show
    }

    // MARK: - Layout

    @Test
    func `A stored layout takes in a section it has never seen at its default place`() {
        let stored = UsageSectionID.defaultOrder.filter { $0 != .gaps }.map(\.rawValue) + ["retired"]
        let layout = UsageLayout(order: stored, hidden: ["runs", "retired"])

        #expect(layout.order == UsageSectionID.defaultOrder)
        #expect(layout.hidden == [.runs])
        #expect(layout.shown.count == UsageSectionID.allCases.count - 1)
        #expect(!layout.shown(in: .howOften).contains(.runs))
    }

    @Test
    func `A move reorders one group and leaves the others in place`() {
        var layout = UsageLayout.default
        layout.move(in: .when, fromOffsets: [0], toOffset: 2)

        #expect(layout.sections(in: .when) == [.weekClock, .activity, .hourRows, .daySpan])
        #expect(layout.sections(in: .howOften) == UsageLayout.default.sections(in: .howOften))
        #expect(layout.order.first == .overview)
        #expect(Set(layout.order).count == UsageSectionID.allCases.count)
    }

    @Test
    func `The layout store persists a change and forgets it on reset`() throws {
        let suite = "UsageInsightsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = UsageLayoutStore(defaults: defaults)
        #expect(store.isDefault)
        store.setHidden(.felt, true)
        store.move(in: .together, fromOffsets: [2], toOffset: 0)

        let reread = UsageLayoutStore(defaults: defaults)
        #expect(reread.layout.hidden == [.felt])
        #expect(reread.layout.sections(in: .together) == [.dayStack, .coUse, .order])

        reread.reset()
        #expect(defaults.stringArray(forKey: UsageLayoutStore.orderKey) == nil)
        #expect(UsageLayoutStore(defaults: defaults).isDefault)
    }

    @Test
    func `A preset sets which sections show and keeps the user's order`() throws {
        let suite = "UsageInsightsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = UsageLayoutStore(defaults: defaults)
        #expect(store.layout.preset == .everything)
        store.move(in: .when, fromOffsets: [0], toOffset: 2)
        store.apply(.dailyMeds)

        let reread = UsageLayoutStore(defaults: defaults)
        #expect(reread.layout.preset == .dailyMeds)
        #expect(reread.layout.sections(in: .when) == [.weekClock, .activity, .hourRows, .daySpan])
        #expect(reread.layout.shown(in: .when) == [.weekClock, .activity, .daySpan])
        #expect(reread.layout.shown(in: .sessions) == [.heart])

        reread.setHidden(.heart, true)
        #expect(reread.layout.preset == nil)
        reread.apply(.everything)
        #expect(reread.layout.hidden.isEmpty)
        #expect(Set(UsagePreset.allCases.map(\.hidden)).count == UsagePreset.allCases.count)
    }

    @Test
    func `Every section left off the screen for lack of data says what it needs`() {
        let alwaysFilled: Set<UsageSectionID> = [.overview, .activity, .weekClock, .trends, .routes]
        for section in UsageSectionID.allCases {
            #expect((section.requirement == nil) == alwaysFilled.contains(section))
        }
    }
}
