import Foundation
import SwiftData

/// Everything the pipeline asks of the app around it: the clock, the lens,
/// the lock, and which journal a call reads or writes. The app runs on
/// each member's default; a test replaces the ones it needs to hold still.
@MainActor
struct AgentEnvironment {
    var now: @MainActor () -> Date = { DebugClock.now }
    /// The journal lens that shows.
    var lens: @MainActor () -> JournalLens = { PrivacySettings.lens() }
    /// Where a lens keeps its agent files, or `nil` when the lens has no
    /// journal in reach. The real journal's folder is the owner's, whatever
    /// shows; the decoy's is found only while the decoy shows, since the
    /// directory names only the journal on screen.
    var folder: @MainActor (JournalLens) -> URL? = { lens in
        switch lens {
        case .real:
            return AgentFiles.folder(forOwner: ProfileRegistry.ownerID())
        case .decoy:
            let directory = ProfileDirectory.shared
            return directory.lens == .decoy ? AgentFiles.folder(forOwner: directory.owner.id) : nil
        }
    }
    /// Whether this device's files can be read yet. Before the first unlock
    /// after a restart they cannot, and no grant can be checked.
    var filesAreReadable: @MainActor () -> Bool = { ProfileDirectory.shared.protectedData.isAvailable }
    /// Piru's lock, asked through ``DoseIntentLogger/journalIsOpen(lock:)``.
    var lock: AppLockStore = .shared
    /// The journal a read is answered from. It never moves the screen.
    var readJournal: @MainActor () -> ModelContainer? = { DoseIntentLogger.readableJournal() }
    /// The journal a write lands in: one of this device's own, leaving a
    /// linked profile first.
    var writeJournal: @MainActor () -> ModelContainer? = { DoseIntentLogger.ownJournal() }
    /// Whether `container` stands in for a journal that is sealed or did not
    /// open. Nothing is read from or written to a stand-in.
    var journalIsStandIn: @MainActor (ModelContainer) -> Bool = { StoreLaunchState.shared.sealedUntilUnlock || $0.isLaunchFallback }
    /// The profile whose journal ``readJournal`` and ``writeJournal`` answer with.
    var journalID: @MainActor () -> UUID = {
        let directory = ProfileDirectory.shared
        return directory.showsLinkedProfile ? directory.owner.id : directory.activeProfileID
    }
    /// The custom substances of the journal being read.
    var customs: @MainActor () -> [CustomSubstanceEntry] = { CustomSubstanceStore.shared.all }
    /// The body weight the models run on for `container`'s journal.
    var weightKg: @MainActor (ModelContainer) -> Double = { AgentEnvironment.weightKg(in: $0) }
    /// The name of the profile a call is answered from.
    var profileLabel: @MainActor () -> String? = {
        let directory = ProfileDirectory.shared
        return (directory.showsLinkedProfile ? directory.owner : directory.activeProfile).name
    }
    /// What must be ready before a handler runs.
    var prepare: @MainActor (ModelContainer) async -> Void = { await AgentEnvironment.prepare($0) }

    /// The catalog is loaded, and the journal on screen has its running
    /// session recovered, as a launch in the background would leave it.
    static func prepare(_ container: ModelContainer) async {
        await SubstanceStore.shared.ensureAllLoaded()
        if container === DoseIntentLogger.boundContainer {
            ActiveSessionManager.shared.recoverSession(container: container)
        }
    }

    /// The weight recorded in `container`'s journal, or the population default
    /// when none is. The journal on screen answers through the profile store
    /// bound to it; any other is read from its own record.
    static func weightKg(in container: ModelContainer) -> Double {
        if container === DoseIntentLogger.boundContainer {
            return UserProfileStore.shared.effectiveWeightKg
        }
        let record = try? container.mainContext.fetch(FetchDescriptor<UserProfileRecord>()).first
        guard let weight = record?.bodyWeightKg, UserProfileStore.weightRangeKg.contains(weight) else {
            return UserProfileStore.defaultWeightKg
        }
        return weight
    }
}
