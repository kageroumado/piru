import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Piru

@MainActor
@Suite("TimelineVisibility")
struct TimelineVisibilityTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    // MARK: - Persistence codec

    @Test
    func `Encode and decode preserve chemical names with commas and normalize case`() {
        let raw = TimelineVisibility.encode(["Caffeine", "2,5-DMA", " 1,4-Butanediol ", "caffeine", ""])
        let decoded = TimelineVisibility.decode(raw)
        #expect(decoded == ["1,4-butanediol", "2,5-dma", "caffeine"])
        #expect(TimelineVisibility.decode("").isEmpty)
    }

    @Test
    func `Toggling adds and removes canonical keys cleanly across aliases`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let added = TimelineVisibility.toggling("Ethanol", in: "")
        #expect(TimelineVisibility.decode(added) == ["alcohol"])
        let removed = TimelineVisibility.toggling("Alcohol", in: added)
        #expect(TimelineVisibility.decode(removed).isEmpty)
    }

    @Test
    func `Matching resolves aliases and regional names to the canonical hidden key`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let hidden = TimelineVisibility.decode(TimelineVisibility.encode(["Alcohol", "Acetaminophen"]))
        #expect(TimelineVisibility.hides(substanceName: "Alcohol", hidden: hidden))
        #expect(TimelineVisibility.hides(substanceName: "Ethanol", hidden: hidden))
        #expect(TimelineVisibility.hides(substanceName: "Paracetamol", hidden: hidden))
        #expect(!TimelineVisibility.hides(substanceName: "Caffeine", hidden: hidden))
        #expect(!TimelineVisibility.hides(substanceName: "Alcohol", hidden: []))

        let alcoholState = try #require(
            ActiveSubstanceState.from(entry: DoseEntry(substance: "Ethanol", amount: 14, unit: "g"), tint: .neutral),
        )
        #expect(TimelineVisibility.hides(state: alcoholState, hidden: hidden))
    }

    // MARK: - TimelineStripBuilder filtering (effect mode and PK mode)

    @Test
    func `TimelineStripBuilder omits hidden substances from effect curves while keeping their entries visible`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let now = Date.now
        let caffeine = DoseEntry(substance: "Caffeine", amount: 150, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-3_600))
        let amphetamine = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-3_500))
        context.insert(caffeine)
        context.insert(amphetamine)
        try context.save()
        let entries = [amphetamine, caffeine]

        let style = TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false)
        var unfiltered = try #require(TimelineStripBuilder(
            entries: entries, colors: [], colorMap: [:],
            zoom: 1, compressGaps: true, style: style,
        ))
        var filtered = try #require(TimelineStripBuilder(
            entries: entries, colors: [], colorMap: [:],
            zoom: 1, compressGaps: true, style: style,
            hiddenCurveSubstances: ["caffeine"],
        ))

        let unfilteredSeries = (0 ..< unfiltered.sliceCount).flatMap { unfiltered.layout(sliceAt: $0).series }
        let filteredSlices = (0 ..< filtered.sliceCount).map { filtered.layout(sliceAt: $0) }
        let filteredSeries = filteredSlices.flatMap(\.series)
        let filteredEntryIDs = Set(filteredSlices.flatMap(\.cardGroups).flatMap(\.items).map(\.id))

        // Unfiltered draws both Caffeine and Amphetamine curves; filtered omits Caffeine's curve only.
        #expect(unfilteredSeries.contains { $0.label.localizedCaseInsensitiveContains("Caffeine") })
        #expect(!filteredSeries.contains { $0.label.localizedCaseInsensitiveContains("Caffeine") })
        #expect(filteredSeries.contains { $0.label.localizedCaseInsensitiveContains("Amphetamine") })
        // Both dose bubbles stay visible on the strip.
        #expect(filteredEntryIDs.contains(caffeine.id))
        #expect(filteredEntryIDs.contains(amphetamine.id))
    }

    @Test
    func `TimelineStripBuilder omits hidden substances from PK curves while keeping their entries visible`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let now = Date.now
        let caffeine = DoseEntry(substance: "Caffeine", amount: 150, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-3_600))
        let amphetamine = DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: now.addingTimeInterval(-3_500))
        context.insert(caffeine)
        context.insert(amphetamine)
        try context.save()
        let entries = [amphetamine, caffeine]

        let style = TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: true)
        var filtered = try #require(TimelineStripBuilder(
            entries: entries, colors: [], colorMap: [:],
            zoom: 1, compressGaps: true, style: style,
            hiddenCurveSubstances: ["caffeine"],
        ))

        let slices = (0 ..< filtered.sliceCount).map { filtered.layout(sliceAt: $0) }
        let series = slices.flatMap(\.series)
        let entryIDs = Set(slices.flatMap(\.cardGroups).flatMap(\.items).map(\.id))

        #expect(!series.contains { $0.label.localizedCaseInsensitiveContains("Caffeine") })
        #expect(series.contains { $0.label.localizedCaseInsensitiveContains("Amphetamine") })
        #expect(entryIDs.contains(caffeine.id))
        #expect(entryIDs.contains(amphetamine.id))
    }

    // MARK: - JournalModel session cards

    @Test
    func `JournalModel hides chosen substance curves from session cards while keeping the entries in the session`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try makeContext()
        let base = Date.now.addingTimeInterval(-2 * 3_600)
        context.insert(DoseEntry(substance: "Caffeine", amount: 150, unit: "mg", route: .oral, timestamp: base))
        context.insert(DoseEntry(substance: "Amphetamine", amount: 20, unit: "mg", route: .oral, timestamp: base.addingTimeInterval(300)))
        try context.save()
        SessionService.assignUnassignedDoses(in: context)
        try context.save()
        let entries = try context.fetch(
            FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]),
        )

        let model = JournalModel()
        model.refreshColorMap([])
        await model.rebuildDerived(entries: entries, colors: [])

        model.regroup(
            entries: entries, grouping: .byDay, groupKey: .substance, searchText: "",
            stackRedoses: true, revision: 1, dayBoundaryHour: 4,
            hiddenTimelineSubstances: ["caffeine"],
        )

        let card = try #require(model.sessionDays.first?.sessions.first)
        // Both entries remain visible in the session log.
        #expect(card.entries.count == 2)
        // Only Amphetamine draws on the session card's mini timeline.
        #expect(card.states.allSatisfy { $0.canonicalName.caseInsensitiveCompare("Caffeine") != .orderedSame })
        #expect(card.states.contains { $0.canonicalName.caseInsensitiveCompare("Amphetamine") == .orderedSame })
    }

    // MARK: - Exported settings registration

    @Test
    func `Hidden timeline substances setting is registered in ExportedSettings`() throws {
        let setting = try #require(ExportedSettings.all.first { $0.key == DefaultsKey<String>.timelineHiddenSubstances.name })
        #expect(setting.domain == .appGroup)
        #expect(setting.kind == .string)
    }
}
