import Foundation
import SwiftUI

extension Array where Element: Equatable {
    func ends(with suffix: [Element]) -> Bool {
        count >= suffix.count && Array(self[(count - suffix.count)...]) == suffix
    }
}

nonisolated extension Array {
    /// The first index whose element satisfies `predicate`, in an array where
    /// every element that does comes after every one that doesn't; `count`
    /// when none does.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }
}

extension Array {
    /// The rows a list with a ``UsageShowAllButton`` draws: the first
    /// `collapsed`, or once opened the first `limit`.
    func shown(expanded: Bool, collapsed: Int, limit: Int = UsageShowAllButton.defaultLimit) -> [Element] {
        Array(prefix(expanded ? limit : collapsed))
    }
}

extension Array {
    /// Removes the elements at `offsets` that are still in range, skipping the
    /// rest. A List's `onDelete` hands these in, and on Android a swipe can
    /// report its delete twice: the second offset points into a list already
    /// one shorter, where `remove(atOffsets:)` traps.
    mutating func remove(inRangeOffsets offsets: IndexSet) {
        let valid = IndexSet(offsets.filter { indices.contains($0) })
        guard !valid.isEmpty else { return }
        remove(atOffsets: valid)
    }
}
