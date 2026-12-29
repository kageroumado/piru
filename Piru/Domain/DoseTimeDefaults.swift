import Foundation

/// The user-configurable relative-time and duration presets shown in the "When"
/// menu, stored as comma-joined lists in the shared app-group suite. Parse falls
/// back to the defaults for empty/garbled input, so a bad write can never leave
/// the menu broken.
enum DoseTimeDefaults {
    static let suite = AppIdentity.appGroup
    static let choicesKey = "doseTimeOffsetChoices"
    static let durationChoicesKey = "doseTimeDurationChoices"

    static let defaultChoices = [15, 30, 60, 120]
    nonisolated static let defaultRaw = "15,30,60,120"

    /// One duration shortcut in the "When" menu: consumed uniformly over
    /// `minutes`, either starting now (`Over 30 min`) or ending now (`Last 30 min`).
    struct DurationChoice: Equatable, Hashable, Identifiable {
        enum Anchor: String, Equatable, Hashable, CaseIterable {
            /// Starts at commit time and runs forward (`[now, now + minutes]`).
            case startingNow
            /// Ends at commit time, spanning the preceding minutes (`[now - minutes, now]`).
            case endingNow
        }

        let minutes: Int
        let anchor: Anchor

        var id: String {
            anchor == .endingNow ? "-\(minutes)" : "+\(minutes)"
        }

        var trayTime: TrayTime {
            switch anchor {
            case .startingNow: .over(minutes: minutes)
            case .endingNow: .overLast(minutes: minutes)
            }
        }

        var label: String {
            switch anchor {
            case .startingNow: TrayTime.nextLabel(minutes: minutes)
            case .endingNow: TrayTime.overLastLabel(minutes: minutes)
            }
        }
    }

    static let defaultDurationChoices: [DurationChoice] = [
        DurationChoice(minutes: 30, anchor: .startingNow),
        DurationChoice(minutes: 60, anchor: .startingNow),
        DurationChoice(minutes: 30, anchor: .endingNow),
    ]
    nonisolated static let defaultDurationRaw = "30,60,-30"
    /// Stored when the user explicitly removes every duration shortcut, while
    /// keeping the always-visible "Pick time range…" split in the menu.
    static let emptyDurationsSentinel = "none"

    /// A single preset spans one minute to a full day.
    static let range = 1 ... (24 * 60)
    /// The menu stays legible with a bounded number of presets per section.
    static let maxCount = 6

    static func parse(_ raw: String) -> [Int] {
        let minutes = raw
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { range.contains($0) }
        return minutes.isEmpty ? defaultChoices : minutes
    }

    static func format(_ choices: [Int]) -> String {
        choices.map(String.init).joined(separator: ",")
    }

    static func parseDurations(_ raw: String) -> [DurationChoice] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == emptyDurationsSentinel { return [] }
        var seen = Set<DurationChoice>()
        var choices: [DurationChoice] = []
        for token in trimmed.split(separator: ",") {
            let part = token.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            let anchor: DurationChoice.Anchor = part.hasPrefix("-") ? .endingNow : .startingNow
            let digits = part.hasPrefix("-") || part.hasPrefix("+") ? String(part.dropFirst()) : part
            guard let minutes = Int(digits), range.contains(minutes) else { continue }
            let choice = DurationChoice(minutes: minutes, anchor: anchor)
            if seen.insert(choice).inserted { choices.append(choice) }
        }
        return choices.isEmpty ? defaultDurationChoices : choices
    }

    static func formatDurations(_ choices: [DurationChoice]) -> String {
        guard !choices.isEmpty else { return emptyDurationsSentinel }
        return choices.map { choice in
            choice.anchor == .endingNow ? "-\(choice.minutes)" : "\(choice.minutes)"
        }.joined(separator: ",")
    }
}
