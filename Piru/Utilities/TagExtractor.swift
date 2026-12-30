import Foundation

enum TagExtractor {
    /// A `#` and the word after it, held once: imports run this per note.
    private static let hashtag = #/#(\w+)/#

    /// Extract hashtags from text (e.g., "#headache #sleep" -> ["headache", "sleep"])
    static func extractTags(from text: String) -> [String] {
        var seen = Set<String>()
        return text.matches(of: hashtag).compactMap { match in
            let tag = match.output.1.lowercased()
            return seen.insert(tag).inserted ? tag : nil
        }
    }

    /// Common tag suggestions for quick access (canonical lowercase slugs kept
    /// stable for storage, sync, and backup compatibility).
    static let suggestions = [
        "headache", "anxiety", "sleep", "pain", "nausea",
        "mood", "energy", "focus", "relax", "appetite",
    ]

    /// Localized display label for a tag slug. Built-in suggestions localize
    /// across all shipped languages while custom user tags return verbatim.
    nonisolated static func localizedDisplayName(for tag: String) -> String {
        switch tag.lowercased() {
        case "headache": String(localized: "headache", comment: "Tag suggestion")
        case "anxiety": String(localized: "anxiety", comment: "Tag suggestion")
        case "sleep": String(localized: "sleep", comment: "Tag suggestion")
        case "pain": String(localized: "pain", comment: "Tag suggestion")
        case "nausea": String(localized: "nausea", comment: "Tag suggestion")
        case "mood": String(localized: "mood", comment: "Tag suggestion")
        case "energy": String(localized: "energy", comment: "Tag suggestion")
        case "focus": String(localized: "focus", comment: "Tag suggestion")
        case "relax": String(localized: "relax", comment: "Tag suggestion")
        case "appetite": String(localized: "appetite", comment: "Tag suggestion")
        default: tag
        }
    }
}
