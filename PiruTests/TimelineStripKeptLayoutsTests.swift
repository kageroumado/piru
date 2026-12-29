import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Piru

/// After a commit or a clock tick the strip keeps the day slices the change
/// cannot have moved (``TimelineStripBuilder/layouts(keptFrom:layouts:)``)
/// and lays out the rest. These pin that the strip made that way is the one
/// a build of every slice makes.
@MainActor
@Suite("Timeline strip kept layouts", .serialized)
struct TimelineStripKeptLayoutsTests {
    private func makeContext() throws -> (ModelContext, ModelContainer) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return (ModelContext(container), container)
    }

    /// 09:00 on the day `daysAgo` before `now`'s, plus `minutes`.
    private func time(daysAgo: Int, minutes: Double = 0, before now: Date) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
        return day.addingTimeInterval(9 * 3_600 + minutes * 60)
    }

    /// Sixty days: caffeine every morning but each seventh, which the strip
    /// skips, and amphetamine beside it every third.
    private func seed(in context: ModelContext, now: Date) throws -> [DoseEntry] {
        var entries: [DoseEntry] = []
        for day in 1 ... 60 where !day.isMultiple(of: 7) {
            entries.append(DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: time(daysAgo: day, before: now)))
            if day.isMultiple(of: 3) {
                entries.append(DoseEntry(substance: "Amphetamine", amount: 10, unit: "mg", timestamp: time(daysAgo: day, minutes: 45, before: now)))
            }
        }
        for entry in entries {
            context.insert(entry)
        }
        try context.save()
        return entries
    }

    private func builder(
        _ entries: [DoseEntry],
        now: Date,
        colorMap: [String: Color] = [:],
        curveScale: TimelineCurveScale = .doseStrength,
        heartRate: [HeartRateSample] = [],
        resolved: TimelineStripBuilder.Resolved? = nil,
    ) throws -> TimelineStripBuilder {
        try #require(TimelineStripBuilder(
            entries: entries.sorted { $0.timestamp > $1.timestamp },
            colors: [],
            colorMap: colorMap,
            zoom: 1,
            compressGaps: true,
            style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false),
            curveScale: curveScale,
            heartRate: heartRate,
            resolved: resolved,
            now: now,
        ))
    }

    /// The journal day `daysAgo` before `now`'s, as its slice is dated.
    private func day(_ daysAgo: Int, before now: Date) -> Date {
        Calendar.current.startOfDay(for: time(daysAgo: daysAgo, before: now))
    }

    /// The seeded caffeine dose of the day `daysAgo` before `now`'s.
    private func caffeine(daysAgo: Int, in entries: [DoseEntry], before now: Date) throws -> DoseEntry {
        let timestamp = time(daysAgo: daysAgo, before: now)
        return try #require(entries.first { $0.timestamp == timestamp && $0.substance == "Caffeine" })
    }

    /// The shared stores every slice is laid out from. Another suite in
    /// this process can move them between two builds, and then no slice is
    /// kept: the kept count is checked only when none did.
    private var sharedInputs: String {
        "\(CustomSubstanceStore.shared.revision)|\(UserProfileStore.shared.effectiveWeightKg)|\(SubstanceStore.shared.dataSignature)"
    }

    private func layouts(_ builder: TimelineStripBuilder) -> [TimelineDayLayout] {
        var builder = builder
        return (0 ..< builder.sliceCount).map { builder.layout(sliceAt: $0) }
    }

    /// The strip for `entries` at `now`, keeping what `last` allows, with
    /// how many slices it kept.
    private func strip(
        _ entries: [DoseEntry], now: Date, keepingFrom last: (builder: TimelineStripBuilder, layouts: [TimelineDayLayout]),
    ) throws -> (builder: TimelineStripBuilder, layouts: [TimelineDayLayout], keptCount: Int) {
        try strip(builder(entries, now: now), keepingFrom: last)
    }

    /// The strip `next` lays out, keeping what `last` allows, with how many
    /// slices it kept.
    private func strip(
        _ next: TimelineStripBuilder, keepingFrom last: (builder: TimelineStripBuilder, layouts: [TimelineDayLayout]),
    ) -> (builder: TimelineStripBuilder, layouts: [TimelineDayLayout], keptCount: Int) {
        var next = next
        let kept = next.layouts(
            keptFrom: last.builder,
            layouts: Dictionary(last.layouts.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first }),
        )
        var built: [TimelineDayLayout] = []
        for index in 0 ..< next.sliceCount {
            if let layout = kept[index] {
                built.append(layout)
            } else {
                built.append(next.layout(sliceAt: index))
            }
        }
        return (next, built, kept.count { $0 != nil })
    }

    /// Builds the strip with `make`, applies `change`, and builds it again
    /// keeping what the first build allows: the result has to be the strip a
    /// build of every slice makes. `change` has to alter the slice dated
    /// `watched`, and each case is built so that only the guard under test
    /// turns that slice away, which fails the case when the guard is gone.
    private func expectKeptMatchesFull(
        _ label: Comment,
        watched: Date,
        make: () async throws -> TimelineStripBuilder,
        change: () throws -> Void,
    ) async throws {
        let first = try await make()
        let before = layouts(first)
        try change()
        let next = try await strip(make(), keepingFrom: (first, before))
        let full = try await layouts(make())
        #expect(next.layouts == full, label)
        let old = before.first { $0.date == watched }
        let new = full.first { $0.date == watched }
        #expect(old != nil && new != nil && old != new, label)
    }

    @Test
    func `A dose added, edited and deleted in the newest, a middle and the oldest day`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let start = DebugClock.now
        var now = start
        var entries = try seed(in: context, now: start)
        var inputs = sharedInputs
        let first = try builder(entries, now: now)
        var last = (builder: first, layouts: layouts(first))
        try #require(last.layouts.count > 40)

        /// Applies `change`, lets the clock run five minutes, and checks the
        /// strip that keeps slices against a build of every slice.
        func check(_ label: Comment, keepsAtLeast minimum: Int, _ change: () throws -> Void) throws {
            try change()
            try context.save()
            now = now.addingTimeInterval(300)
            let next = try strip(entries, now: now, keepingFrom: last)
            let full = try layouts(builder(entries, now: now))
            #expect(next.layouts == full, label)
            if sharedInputs == inputs {
                #expect(next.keptCount >= minimum, label)
            }
            inputs = sharedInputs
            last = (next.builder, next.layouts)
        }

        func add(_ substance: String, _ amount: Double, at timestamp: Date) {
            let entry = DoseEntry(substance: substance, amount: amount, unit: "mg", timestamp: timestamp)
            context.insert(entry)
            entries.append(entry)
        }
        func entry(daysAgo: Int) throws -> DoseEntry {
            let timestamp = time(daysAgo: daysAgo, before: start)
            return try #require(entries.first { abs($0.timestamp.timeIntervalSince(timestamp)) < 7_200 && $0.substance == "Caffeine" })
        }
        func delete(_ entry: DoseEntry) {
            entries.removeAll { $0 === entry }
            context.delete(entry)
        }

        try check("the clock alone", keepsAtLeast: 40) {}

        // The newest day: everything older stays.
        try check("added in the newest day", keepsAtLeast: 40) {
            add("Caffeine", 80, at: now.addingTimeInterval(-900))
        }
        try check("edited in the newest day", keepsAtLeast: 40) {
            let dose = try #require(entries.last)
            dose.amount = 160
        }
        try check("deleted in the newest day", keepsAtLeast: 40) {
            try delete(#require(entries.last))
        }

        // A middle day: the days below it stay.
        try check("added in a middle day", keepsAtLeast: 15) {
            add("Caffeine", 150, at: time(daysAgo: 30, minutes: 240, before: start))
        }
        try check("edited in a middle day", keepsAtLeast: 15) {
            let dose = try entry(daysAgo: 29)
            dose.amount = 300
            dose.timestamp = dose.timestamp.addingTimeInterval(1_800)
        }
        try check("deleted in a middle day", keepsAtLeast: 15) {
            try delete(entry(daysAgo: 31))
        }

        // The oldest day: the map is measured up from it, so nothing has to stay.
        try check("added in the oldest day", keepsAtLeast: 0) {
            add("Amphetamine", 5, at: time(daysAgo: 60, minutes: -60, before: start))
        }
        try check("edited in the oldest day", keepsAtLeast: 0) {
            let dose = try entry(daysAgo: 60)
            dose.amount = 40
        }
        try check("deleted in the oldest day", keepsAtLeast: 0) {
            try delete(entry(daysAgo: 60))
        }
    }

    @Test
    func `Body-load curves keep nothing`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        let entries = try seed(in: context, now: now)
        func pkBuilder() throws -> TimelineStripBuilder {
            try #require(TimelineStripBuilder(
                entries: entries.sorted { $0.timestamp > $1.timestamp },
                colors: [],
                colorMap: [:],
                zoom: 1,
                compressGaps: true,
                style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: true),
                now: now,
            ))
        }
        let first = try pkBuilder()
        let kept = try pkBuilder().layouts(
            keptFrom: first,
            layouts: Dictionary(layouts(first).map { ($0.date, $0) }, uniquingKeysWith: { layout, _ in layout }),
        )

        #expect(kept.allSatisfy { $0 == nil })
    }

    @Test
    func `A note added in a middle day's session`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        let entries = try seed(in: context, now: now)
        // Day 30 holds caffeine and amphetamine: one session for both.
        let session = Session(startDate: time(daysAgo: 30, before: now))
        context.insert(session)
        for entry in entries where Calendar.current.isDate(entry.timestamp, inSameDayAs: time(daysAgo: 30, before: now)) {
            entry.session = session
        }
        try context.save()

        try await expectKeptMatchesFull("a note", watched: day(30, before: now)) {
            try builder(entries, now: now)
        } change: {
            context.insert(SessionNote(timestamp: time(daysAgo: 30, minutes: 90, before: now), text: "Calmer now", session: session))
            try context.save()
        }
    }

    @Test
    func `Heart-rate samples arriving for a middle day`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        let entries = try seed(in: context, now: now)
        var heartRate: [HeartRateSample] = []

        try await expectKeptMatchesFull("heart rate", watched: day(30, before: now)) {
            try builder(entries, now: now, heartRate: heartRate)
        } change: {
            heartRate = (0 ..< 12).map { step in
                HeartRateSample(date: time(daysAgo: 30, minutes: Double(step) * 15, before: now), bpm: 72 + Double(step) * 2)
            }
        }
    }

    /// The curve-color compare: an amphetamine dose at 02:00 belongs to the
    /// journal day before, so the newer day draws its curve beside caffeine
    /// bubbles only, and a recolor changes nothing else there.
    @Test
    func `A recolor of a curve that crosses into a day without its bubble`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        var entries = try seed(in: context, now: now)
        let crossing = DoseEntry(substance: "Amphetamine", amount: 10, unit: "mg", timestamp: time(daysAgo: 22, minutes: -420, before: now))
        context.insert(crossing)
        entries.append(crossing)
        try context.save()
        var colorMap: [String: Color] = [:]

        try await expectKeptMatchesFull("a recolor", watched: day(22, before: now)) {
            try builder(entries, now: now, colorMap: colorMap)
        } change: {
            colorMap = ["amphetamine": .orange]
        }
    }

    /// The weights compare at a scale other than dose strength: under All
    /// Time every caffeine curve is scaled to the strongest one, so raising
    /// a middle day's dose lowers the curves of the days below it.
    @Test
    func `A middle day's dose raised under the All Time scale`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        let entries = try seed(in: context, now: now)

        try await expectKeptMatchesFull("relative weights", watched: day(45, before: now)) {
            try builder(entries, now: now, curveScale: .allTime)
        } change: {
            try caffeine(daysAgo: 30, in: entries, before: now).amount = 400
            try context.save()
        }
    }

    /// The milestone window: a dose at 02:00 marks its come-up in its own
    /// journal day while it runs alone. A dose turning up at 04:45, in the
    /// newer day, overlaps it and takes those marks away, though nothing
    /// before the day's top changed. The 04:45 dose starts as a substance with
    /// no curve and is renamed to amphetamine, so the map has a breakpoint
    /// there in both builds.
    @Test
    func `A dose in the newer day overlapping one that crosses the day boundary`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        var entries = try seed(in: context, now: now)
        let early = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: time(daysAgo: 25, minutes: -420, before: now))
        let later = DoseEntry(substance: "Zz Test Compound", amount: 10, unit: "mg", timestamp: time(daysAgo: 25, minutes: -255, before: now))
        for entry in [early, later] {
            context.insert(entry)
            entries.append(entry)
        }
        try context.save()

        try await expectKeptMatchesFull("a milestone window", watched: day(26, before: now)) {
            try builder(entries, now: now)
        } change: {
            later.substance = "Amphetamine"
            try context.save()
        }
    }

    /// Two curves of equal area in one slice are drawn in one order in every
    /// build. A dose taken twice with one of the two retitled is such a pair;
    /// a dictionary's iteration order differs from one build to the next, so
    /// several rebuilds after a change elsewhere catch an order taken from it.
    @Test
    func `Two curves of equal area in a kept day`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        var entries = try seed(in: context, now: now)
        let twin = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: time(daysAgo: 20, before: now))
        context.insert(twin)
        entries.append(twin)
        try context.save()

        func make() async throws -> TimelineStripBuilder {
            var resolved = try #require(await TimelineStripBuilder.resolve(
                entries.sorted { $0.timestamp > $1.timestamp }, colors: [], colorMap: [:], sessions: [:], now: now,
            ))
            let id = twin.persistentModelID
            resolved.states[id] = resolved.states[id]?.titled("Caffeine Twin")
            return try builder(entries, now: now, resolved: resolved)
        }

        let first = try await make()
        var last = (builder: first, layouts: layouts(first))
        let watched = try #require(last.layouts.first { $0.date == day(20, before: now) })
        let areas = watched.series.map { $0.points.reduce(0) { $0 + $1.v } }
        #expect(zip(areas, areas.dropFirst()).contains { $0 == $1 }, "the twin draws a curve of the same area")

        for round in 1 ... 6 {
            let dose = DoseEntry(substance: "Caffeine", amount: 50, unit: "mg", timestamp: now.addingTimeInterval(-Double(round) * 240))
            context.insert(dose)
            entries.append(dose)
            try context.save()
            let next = try await strip(make(), keepingFrom: last)
            let full = try await layouts(make())
            #expect(next.layouts == full, "round \(round)")
            last = (next.builder, next.layouts)
        }
    }

    /// A clock tick with the log unchanged keeps the curve tables and swaps
    /// in the later resolve: the strip it lays out is the one tables made
    /// afresh at that clock lay out.
    @Test
    func `Curve tables kept across a clock tick lay out the strip fresh ones do`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (context, container) = try makeContext()
        defer { withExtendedLifetime(container) {} }
        let now = DebugClock.now
        var entries = try seed(in: context, now: now)
        let running = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", timestamp: now.addingTimeInterval(-40 * 60))
        context.insert(running)
        entries.append(running)
        try context.save()
        let sorted = entries.sorted { $0.timestamp > $1.timestamp }
        let style = TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false)

        func curves(at clock: Date) async throws -> TimelineStripBuilder.Curves {
            let resolved = try #require(await TimelineStripBuilder.resolve(sorted, colors: [], colorMap: [:], sessions: [:], now: clock))
            return try #require(TimelineStripBuilder.curves(
                entries: sorted, colors: [], colorMap: [:], style: style, sessions: [:], resolved: resolved, now: clock,
            ))
        }
        func strip(_ curves: TimelineStripBuilder.Curves, at clock: Date) throws -> [TimelineDayLayout] {
            try layouts(#require(TimelineStripBuilder(curves: curves, colorMap: [:], zoom: 1, compressGaps: true, now: clock)))
        }

        let first = try await curves(at: now)
        let tick = now.addingTimeInterval(5 * 60)
        let later = try #require(await TimelineStripBuilder.resolve(sorted, colors: [], colorMap: [:], sessions: [:], now: tick))
        let kept = try #require(first.reused(for: later))
        #expect(try strip(kept, at: tick) == strip(await curves(at: tick), at: tick))

        var moved = later
        moved.states[running.persistentModelID] = nil
        #expect(first.reused(for: moved) == nil)
    }
}
