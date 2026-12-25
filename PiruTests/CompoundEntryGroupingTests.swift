import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Piru

/// Multi-ingredient compound collapsing in journal lists and the timeline strip:
/// grouping by shared `combinationName` or multi-ingredient `productName` within
/// the timestamp window, preserving single-ingredient entries, separating
/// distinct timestamps/sessions, and managing inline expansion state and strip
/// reflow geometry.
@Suite("Compound entry grouping")
struct CompoundEntryGroupingTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func candidate(
        substance: String,
        combinationName: String? = nil,
        productName: String? = nil,
        offsetSeconds: TimeInterval = 0,
        sessionID: UUID? = nil,
    ) -> CompoundEntryGrouping.Candidate {
        CompoundEntryGrouping.Candidate(
            id: UUID(),
            substance: substance,
            combinationName: combinationName,
            productName: productName,
            timestamp: t0.addingTimeInterval(offsetSeconds),
            sessionID: sessionID,
        )
    }

    // MARK: - Grouping rules

    @Test
    func `Entries sharing a combinationName within 60 seconds collapse into one compound row`() throws {
        let sessionID = UUID()
        let inputs = [
            candidate(substance: "Paracetamol", combinationName: "Co-codamol", offsetSeconds: 0, sessionID: sessionID),
            candidate(substance: "Codeine", combinationName: "Co-codamol", offsetSeconds: 15, sessionID: sessionID),
            candidate(substance: "Caffeine", offsetSeconds: 30, sessionID: sessionID),
        ]

        let rows = CompoundEntryGrouping.group(inputs)
        #expect(rows.count == 2)
        guard case let .compound(group) = rows[0] else {
            Issue.record("Expected first row to be a collapsed compound")
            return
        }
        #expect(group.name == "Co-codamol")
        #expect(group.ingredientCount == 2)
        #expect(group.indices == [0, 1])
        #expect(group.timestamp == t0)
        #expect(group.sessionID == sessionID)
        #expect(rows[1] == .single(2))
    }

    @Test
    func `A 30-ingredient multivitamin keyed by productName collapses into one row`() {
        let inputs = (1 ... 30).map { index in
            candidate(substance: "Vitamin \(index)", productName: "Daily Multivitamin", offsetSeconds: Double(index))
        }

        let rows = CompoundEntryGrouping.group(inputs)
        #expect(rows.count == 1)
        guard case let .compound(group) = rows[0] else {
            Issue.record("Expected multivitamin to collapse into one compound")
            return
        }
        #expect(group.name == "Daily Multivitamin")
        #expect(group.ingredientCount == 30)
        #expect(group.indices == Array(0 ..< 30))
        #expect(CompoundEntryGrouping.ingredientCountLabel(group.ingredientCount).contains("30"))
    }

    @Test
    func `Single-ingredient entries and repeated doses of one branded substance stay ungrouped`() {
        let singleCombo = [candidate(substance: "Paracetamol", combinationName: "Co-codamol")]
        #expect(CompoundEntryGrouping.group(singleCombo) == [.single(0)])

        // Two Concerta tablets share productName but only one substance -> never collapse.
        let twoConcertas = [
            candidate(substance: "Methylphenidate", productName: "Concerta", offsetSeconds: 0),
            candidate(substance: "Methylphenidate", productName: "Concerta", offsetSeconds: 20),
        ]
        #expect(CompoundEntryGrouping.group(twoConcertas) == [.single(0), .single(1)])

        // Plain doses with neither combinationName nor productName stay separate.
        let plain = [
            candidate(substance: "Caffeine", offsetSeconds: 0),
            candidate(substance: "L-Theanine", offsetSeconds: 0),
        ]
        #expect(CompoundEntryGrouping.group(plain) == [.single(0), .single(1)])
    }

    @Test
    func `Distinct timestamps more than 60 seconds apart stay separate`() {
        let inputs = [
            candidate(substance: "Paracetamol", combinationName: "Co-codamol", offsetSeconds: 0),
            candidate(substance: "Codeine", combinationName: "Co-codamol", offsetSeconds: 5),
            candidate(substance: "Paracetamol", combinationName: "Co-codamol", offsetSeconds: 120),
            candidate(substance: "Codeine", combinationName: "Co-codamol", offsetSeconds: 125),
        ]

        let rows = CompoundEntryGrouping.group(inputs)
        #expect(rows.count == 2)
        guard case let .compound(first) = rows[0], case let .compound(second) = rows[1] else {
            Issue.record("Expected two separate compound rows for distinct administrations")
            return
        }
        #expect(first.indices == [0, 1])
        #expect(second.indices == [2, 3])

        // Two single entries 61s apart do not merge.
        let separated = [
            candidate(substance: "Paracetamol", combinationName: "Co-codamol", offsetSeconds: 0),
            candidate(substance: "Codeine", combinationName: "Co-codamol", offsetSeconds: 61),
        ]
        #expect(CompoundEntryGrouping.group(separated) == [.single(0), .single(1)])
    }

    @Test
    func `Different sessions keep same-timestamp compound ingredients separate`() {
        let sessionA = UUID()
        let sessionB = UUID()
        let inputs = [
            candidate(substance: "Paracetamol", combinationName: "Co-codamol", offsetSeconds: 0, sessionID: sessionA),
            candidate(substance: "Codeine", combinationName: "Co-codamol", offsetSeconds: 0, sessionID: sessionB),
        ]
        #expect(CompoundEntryGrouping.group(inputs) == [.single(0), .single(1)])
    }

    // MARK: - Expansion state

    @Test
    func `CompoundExpansionState toggles, expands, collapses, and resets cleanly`() {
        let idA = UUID()
        let idB = UUID()
        var state = CompoundExpansionState()
        #expect(!state.isExpanded(idA))

        state.toggle(idA)
        #expect(state.isExpanded(idA))
        #expect(!state.isExpanded(idB))

        state.expand(idB)
        #expect(state.isExpanded(idA))
        #expect(state.isExpanded(idB))

        state.toggle(idA)
        #expect(!state.isExpanded(idA))
        #expect(state.isExpanded(idB))

        state.collapseAll()
        #expect(state.expandedIDs.isEmpty)
    }

    // MARK: - Timeline strip integration & reflow

    @Test @MainActor
    func `TimelineStripBuilder collapses a multi-ingredient compound into one expandable bubble and shifts subsequent groups on expansion`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let context = ModelContext(container)
        defer { withExtendedLifetime(container) {} }

        let base = Calendar.current.startOfDay(for: DebugClock.now).addingTimeInterval(10 * 3_600)
        // Older standalone dose at 10:00, newer 5-ingredient Multivitamin at 12:00
        // (on the vertical strip, newer sits above older).
        let earlierDose = DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: base,
        )
        context.insert(earlierDose)
        var entries: [DoseEntry] = [earlierDose]
        for idx in 1 ... 5 {
            let entry = DoseEntry(
                substance: "Vitamin \(idx)",
                amount: Double(idx * 10),
                unit: "mg",
                route: .oral,
                timestamp: base.addingTimeInterval(2 * 3_600),
                combinationName: "Multivitamin",
            )
            context.insert(entry)
            entries.append(entry)
        }
        try context.save()

        var builder = try #require(TimelineStripBuilder(
            entries: entries,
            colors: [],
            colorMap: [:],
            zoom: 1,
            compressGaps: true,
            style: TimelineDayLayout.Style(showsAxis: true, bubbleStyle: .full, pkMode: false),
        ))
        let layouts = (0 ..< builder.sliceCount).map { builder.layout(sliceAt: $0) }
        let slice = try #require(layouts.first { !$0.cardGroups.isEmpty })

        // Two groups: Multivitamin (newer, top) collapsed into ONE compound bubble
        // holding 5 ingredients, and Caffeine (older, bottom).
        let allItems = slice.cardGroups.flatMap(\.items)
        let firstCompound = allItems.first(where: \.isCompound)
        let compound = try #require(firstCompound)
        #expect(compound.displayName == "Multivitamin")
        #expect(compound.compoundIngredients.count == 5)
        #expect(allItems.count == 2)

        // Expanding the compound bubble adds exact height for its 5 compact child
        // bubbles and shifts the older group below it down by the same amount.
        let childHeight: CGFloat = 40
        let collapsed = slice.expansionLayout(expandedIDs: [], childCardHeight: childHeight)
        #expect(collapsed.totalExtraHeight == 0)

        let expanded = slice.expansionLayout(expandedIDs: [compound.id], childCardHeight: childHeight)
        let expectedExtra = CGFloat(5) * (childHeight + TimelineDayLayout.cardSpacing)
        #expect(expanded.totalExtraHeight == expectedExtra)
        let olderGroup = try #require(slice.cardGroups.first { group in
            group.items.contains { $0.id == earlierDose.id }
        })
        #expect(expanded.groupOffsets[olderGroup.id] == expectedExtra)
    }
}
