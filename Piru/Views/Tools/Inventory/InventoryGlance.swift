import Foundation
import SwiftData

/// What the Tools Inventory card shows: the items in use. Out and Low stock
/// lead, then the item whose substance was dosed most recently (or that was
/// restocked, corrected or added most recently, whichever is later).
///
/// The card keeps its own order, apart from the manager's sort and class
/// grouping: three rows picked by class or by name show stock nobody is
/// taking, while the manager is where the whole inventory is arranged.
@MainActor
final class InventoryGlance {
    static let shared = InventoryGlance()

    private weak var context: ModelContext?
    private var revision: Int?
    private var cached: [String: Date] = [:]

    /// The latest logged dose per substance identity (``InventoryMath/matchKey(for:)``),
    /// read in one pass over the dose log and kept until the log's next commit.
    /// Reading the revision subscribes the calling view to it.
    func latestDoses(in context: ModelContext) -> [String: Date] {
        let revision = DoseLogService.shared.revision(for: context)
        if self.context === context, self.revision == revision {
            return cached
        }
        self.context = context
        self.revision = revision
        cached = Self.latestDoses(of: DoseLogEntries.shared.entries(in: context))
        return cached
    }

    /// The first time each substance identity appears in `entries`, which run
    /// newest first.
    static func latestDoses(of entries: [DoseEntry]) -> [String: Date] {
        var latest: [String: Date] = [:]
        // A dose logged without a PSID resolves through the library; names
        // repeat, so each is resolved once.
        var keyByName: [String: String] = [:]
        for entry in entries where !entry.isExcludedFromInventory {
            let key: String
            if let uid = entry.substanceUID {
                key = uid
            } else if let known = keyByName[entry.substance] {
                key = known
            } else {
                key = InventoryMath.matchKey(for: entry.substance)
                keyByName[entry.substance] = key
            }
            if latest[key] == nil {
                latest[key] = entry.timestamp
            }
        }
        return latest
    }

    /// `items` in the card's order: Out, then Low, then the rest, each by
    /// last use, newest first.
    static func ordered(_ items: [InventoryItem], latestDoses: [String: Date]) -> [InventoryItem] {
        let ranked: [(item: InventoryItem, lastUse: Date)] = items.map { item in
            let dosed: Date = latestDoses[InventoryMath.matchKey(for: item.substance)] ?? .distantPast
            return (item: item, lastUse: max(dosed, item.lastActivity))
        }
        return ranked
            .sorted { lhs, rhs in
                if lhs.item.sortPriority != rhs.item.sortPriority {
                    return lhs.item.sortPriority < rhs.item.sortPriority
                }
                return lhs.lastUse > rhs.lastUse
            }
            .map(\.item)
    }
}
