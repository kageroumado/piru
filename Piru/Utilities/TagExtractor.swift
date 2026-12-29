import Foundation

enum TagExtractor {
    /// A `#` and the word after it, compiled once: imports run this per note.
    private static let hashtag = try? NSRegularExpression(pattern: #"#(\w+)"#)

    /// Extract hashtags from text (e.g., "#headache #sleep" -> ["headache", "sleep"])
    static func extractTags(from text: String) -> [String] {
        guard let regex = hashtag else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range)
        var seen = Set<String>()
        return matches.compactMap { match in
            guard let tagRange = Range(match.range(at: 1), in: text) else { return nil }
            let tag = String(text[tagRange]).lowercased()
            guard !seen.contains(tag) else { return nil }
            seen.insert(tag)
            return tag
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
