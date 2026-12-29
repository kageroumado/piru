import Foundation

nonisolated extension DefaultsKey {
    /// The Journal view's stored raw value, read as text so a value from the five-thumbnail
    /// picker ("Recent", "Substance", "Category") can be rewritten before `journalGrouping`
    /// reads it.
    static var journalGroupingStoredName: DefaultsKey<String?> {
        .init("journalGrouping", default: nil, in: .appGroup)
    }
}
