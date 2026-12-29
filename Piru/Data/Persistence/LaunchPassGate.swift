import Foundation
import SwiftData

/// Skips a launch-time pass over the journal when nothing its work comes from
/// has changed since that pass last ran. A pass that ran under the current
/// token found everything it looks for already handled, so the full fetch it
/// would open with is skipped. Every pass keeps its own idempotent body, so a
/// stale or missing token only costs the scan. Each profile's store keeps its
/// own tokens (`DefaultsKey.launchPassToken(_:)`, per profile).
///
/// The same gate serves a foreground re-activation: the token is read fresh
/// each time, so a dose logged from the widget while the app was away changes
/// it and the pass runs again.
@MainActor
enum LaunchPassGate {
    /// What a pass's work can come from, and so what runs it again.
    enum Source {
        /// Any commit to the dose log, the app's own logs and edits included:
        /// the app build, the persistent store generation
        /// (``DoseLogService/storeGeneration``), and the dose count (widget
        /// writes cannot bump the generation).
        case doseLog
        /// Rows that reached the store without passing the app's own write
        /// paths, which keep the pass's invariant as they write: the app
        /// build (a lightweight migration), the store file's identity (a
        /// restore or a recovery puts another file in its place), the
        /// journal's arrivals (``recordArrivals(in:)``: sync merges, imports,
        /// a rename onto another name), and the widget's commits.
        case arrivals
        /// What resolves a name to its identity, for a pass that stamps one on
        /// the rows still without it: everything ``arrivals`` holds, the
        /// substance database in use, the custom substances, and `pending`
        /// (how many rows of each kind still lack an identity, and the pass's
        /// kill switch). A row written since without an identity moves
        /// `pending`.
        case identity(pending: [Int])
    }

    static func token(_ source: Source, container: ModelContainer) -> String {
        switch source {
        case .doseLog:
            let count = (try? container.mainContext.fetchCount(FetchDescriptor<DoseEntry>())) ?? -1
            return "\(LaunchCacheInputs.appBuild)|\(DoseLogService.storeGeneration)|\(count)"
        case .arrivals:
            let outside = OutsideDoseWrites.count(in: DefaultsSuite.appGroup.store)
            return "\(LaunchCacheInputs.appBuild)|\(storeFileNumber(container))|\(Defaults[.journalArrivals.perProfile])|\(outside)"
        case let .identity(pending):
            let counts = pending.map(String.init).joined(separator: ",")
            let catalog = "\(LaunchCacheInputs.databaseSignature)|\(LaunchCacheInputs.customSubstanceSignature)"
            return "\(token(.arrivals, container: container))|\(catalog)|\(counts)"
        }
    }

    /// Records that rows reached the open journal (or `profileID`'s) other than
    /// through the app's own write paths, so every ``Source/arrivals`` pass
    /// runs at the next launch.
    static func recordArrivals(in profileID: UUID? = nil) {
        let key: DefaultsKey<Int> = profileID.map { .journalArrivals.forProfile($0) } ?? .journalArrivals.perProfile
        Defaults[key] += 1
    }

    /// Run `pass` unless it already ran under this launch's token, and record
    /// the token once it has.
    static func run(
        _ name: String, after source: Source, container: ModelContainer, defaults: UserDefaults = .standard, pass: () -> Void,
    ) {
        let key: DefaultsKey<String?> = .launchPassToken(name).perProfile
        let token = token(source, container: container)
        guard defaults[key] != token else { return }
        pass()
        defaults[key] = token
    }

    /// ``run(_:after:container:defaults:pass:)`` for a pass that does its work
    /// on another actor. The token is read before the pass and recorded after it.
    static func runAsync(
        _ name: String, after source: Source, container: ModelContainer, defaults: UserDefaults = .standard,
        pass: () async -> Void,
    ) async {
        let key: DefaultsKey<String?> = .launchPassToken(name).perProfile
        let token = token(source, container: container)
        guard defaults[key] != token else { return }
        await pass()
        defaults[key] = token
    }

    /// The store file's inode, which a file copied or moved into its place
    /// does not share; 0 for an in-memory store or one not yet on disk.
    private static func storeFileNumber(_ container: ModelContainer) -> Int {
        guard let url = container.configurations.first?.url,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        else { return 0 }
        return (attributes[.systemFileNumber] as? NSNumber)?.intValue ?? 0
    }
}
