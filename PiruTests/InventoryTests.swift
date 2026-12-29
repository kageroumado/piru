import Foundation
import SwiftData
import Testing
@testable import Piru

/// The suites of each topic are nested here, in `InventoryTests+<Topic>.swift`, and share these helpers.
@MainActor
@Suite("Inventory")
enum InventoryTests {
    /// An in-memory store with the full current schema.
    static func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    /// A name guaranteed absent from the substance library, so nothing depends on
    /// bundled data.
    static let drug = "ZZTestInventorySubstance"

    /// Fixed clock so date math is deterministic.
    static let now = Date(timeIntervalSince1970: 1_700_000_000)

    @discardableResult
    static func logDose(
        _ ctx: ModelContext,
        substance: String? = nil,
        amount: Double,
        unit: String = "mg",
        saltForm: String? = nil,
        at offsetHours: Double = 1,
    ) -> DoseEntry {
        let entry = DoseEntry(
            substance: substance ?? drug,
            amount: amount,
            unit: unit,
            saltForm: saltForm,
            timestamp: now.addingTimeInterval(offsetHours * 3_600),
        )
        ctx.insert(entry)
        return entry
    }

    static func makeItem(
        _ ctx: ModelContext,
        substance: String? = nil,
        unit: String = "mg",
        trackingStart: Date? = nil,
        saltForm: String? = nil,
        initial: Double = 0,
    ) -> InventoryItem {
        let start = trackingStart ?? now
        let item = InventoryItem(
            substance: substance ?? drug,
            saltForm: saltForm,
            unit: unit,
            trackingStart: start,
            // The initial amount exists from the start of tracking, so date it at
            // `trackingStart` — otherwise back-dated consumption would floor away
            // before the stock "arrives".
            manualEvents: initial == 0
                ? []
                : [ManualEvent(kind: .initial, amount: initial, date: start)],
        )
        ctx.insert(item)
        return item
    }

    static func allItems(_ ctx: ModelContext) throws -> [InventoryItem] {
        try ctx.fetch(FetchDescriptor<InventoryItem>())
    }
}
