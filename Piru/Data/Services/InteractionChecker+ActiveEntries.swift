import Foundation

extension InteractionChecker {
    /// Filter entries to those still pharmacologically active at `time` —
    /// now, or the moment a backdated dose is being filed at. An entry logged
    /// after `time` passes too: its effects run alongside the backdated dose's,
    /// and the effect-overlap gate decides whether that matters.
    static func activeEntries(from entries: [DoseEntry], at time: Date = .now) -> [DoseEntry] {
        // Substance name → its catalog row and the longest an entry of it can stay active, looked
        // up once per name. Most of a long window is older than that and is dropped on its
        // timestamp alone, before its route is read.
        var windows: [String: ActiveWindow] = [:]
        return entries.filter { entry in
            let window: ActiveWindow
            if let held = windows[entry.substance] {
                window = held
            } else {
                // The batch projection carries the durations and half-life this
                // filter reads — several callers pass the whole dose log, so the
                // full `resolveFull` here would be ~21 SQL per uncached substance.
                window = ActiveWindow(SubstanceLibrary.lookup(entry.substance))
                windows[entry.substance] = window
            }
            if entry.timestamp.addingTimeInterval(window.longestSeconds) <= time { return false }
            if entry.route.isLocalOnly { return false }
            return entry.timestamp.addingTimeInterval(window.seconds(for: entry.route)) > time
        }
    }

    /// How long an entry of one substance counts as active, by route.
    private struct ActiveWindow {
        let substance: Substance?
        /// The longest of ``seconds(for:)`` over every route.
        let longestSeconds: TimeInterval

        init(_ substance: Substance?) {
            self.substance = substance
            guard let substance else {
                longestSeconds = Self.fallbackSeconds
                return
            }
            let durations = substance.routes.compactMap { $0.duration.map { $0.estimatedTotalMinutes * 60 } }
            let unlisted = substance.halfLifeMinutes.map { $0 * 5 * 60 } ?? Self.fallbackSeconds
            longestSeconds = durations.reduce(unlisted) { Swift.max($0, $1) }
        }

        func seconds(for route: RouteOfAdministration) -> TimeInterval {
            // Unknown substance — assume active for 24h as safety fallback
            guard let substance else { return Self.fallbackSeconds }
            if let duration = substance.duration(for: route) {
                return duration.estimatedTotalMinutes * 60
            }
            if let halfLife = substance.halfLifeMinutes {
                // 5 half-lives ≈ 97% eliminated
                return halfLife * 5 * 60
            }
            // No duration or half-life data — assume active for 24h
            return Self.fallbackSeconds
        }

        private static let fallbackSeconds: TimeInterval = 86_400
    }
}
