import Foundation
import SwiftData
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

    private func builder(_ entries: [DoseEntry], now: Date) throws -> TimelineStripBuilder {
        try #require(TimelineStripBuilder(
            entries: entries.sorted { $0.timestamp > $1.timestamp },
            colors: [],
            colorMap: [:],
            zoom: 1,
            compressGaps: true,
            style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false),
            now: now,
        ))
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
        var next = try builder(entries, now: now)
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
}
