import Foundation
import SwiftData

/// A type that holds the journal store, or state derived from it, past one
/// call: it must follow the active profile. ``StoreBinding/bindAll(to:)`` binds
/// every one of them at launch and again on every profile switch.
///
/// A type that declares a stored `ModelContainer?` and is not in
/// ``StoreBinding/boundTypes`` fails `StoreBindingTests`: it would keep reading
/// the previous profile's store after a switch.
@MainActor
protocol StoreBound {
    static func bindStore(_ container: ModelContainer)
}

/// The one list of ``StoreBound`` types, in the order launch binds them.
@MainActor
enum StoreBinding {
    static var boundTypes: [any StoreBound.Type] {
        var types: [any StoreBound.Type] = [
            UserProfileStore.self,
            ToleranceStore.self,
            BodyLevelsManager.self,
            CustomSubstanceStore.self,
            CustomUnitStore.self,
            NotificationPreferencesStore.self,
            AppLanguageModel.self,
            DoseNotificationManager.self,
            ActiveSessionManager.self,
            DayResolveCache.self,
            SearchHistoryStore.self,
            JournalFilters.self,
        ]
        // The App Intents, which Android does not build.
        #if !os(Android)
            types.append(DoseIntentLogger.self)
        #endif
        #if os(iOS)
            types.append(PhoneSyncCoordinator.self)
        #endif
        return types
    }

    /// The types that follow the store on screen into the demo journal and
    /// back (``DemoJournal``): what draws the journal, its levels and its live
    /// session. The rest keep to the person's own store while the demo shows:
    /// their profile (weight, catalog), language, reminders, custom
    /// substances, the Watch and the Shortcuts.
    static var followingTheScreen: [any StoreBound.Type] {
        [
            ToleranceStore.self,
            BodyLevelsManager.self,
            ActiveSessionManager.self,
            DayResolveCache.self,
            SearchHistoryStore.self,
            JournalFilters.self,
        ]
    }

    /// Point every store-backed singleton at `container`, the active profile's
    /// store, and drop what each derived from the previous one.
    static func bindAll(to container: ModelContainer) {
        for type in boundTypes {
            type.bindStore(container)
        }
    }

    /// The store a type that holds the owner's own settings or definitions binds to: the
    /// owner's while a linked profile shows, since the sharer's mirror holds only their doses,
    /// sessions and notes, and a row written there would never leave this device. `container`
    /// otherwise.
    static func ownersWhileLinked(_ container: ModelContainer, directory: ProfileDirectory = .shared) -> ModelContainer {
        guard directory.showsLinkedProfile else { return container }
        return directory.syncContainer ?? container
    }
}

// MARK: - Conformances

extension UserProfileStore: StoreBound {
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: container)
    }
}

extension ToleranceStore: StoreBound {
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: container)
    }
}

extension BodyLevelsManager: StoreBound {
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: container)
    }
}

extension CustomSubstanceStore: StoreBound {
    /// The custom substances, relabels and overrides are the owner's while a linked profile
    /// shows (``StoreBinding/ownersWhileLinked(_:directory:)``): what the sharer's doses and
    /// the Shortcuts catalog are titled by, and where one created from quick log goes.
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: StoreBinding.ownersWhileLinked(container))
    }
}

extension CustomUnitStore: StoreBound {
    /// The owner's, as the custom substances are (``StoreBinding/ownersWhileLinked(_:directory:)``).
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: StoreBinding.ownersWhileLinked(container))
    }
}

extension NotificationPreferencesStore: StoreBound {
    /// The reminders and alerts are the owner's while a linked profile shows, and so are the
    /// preferences that gate them: the owner's store stays bound, and the sharer's mirror is
    /// neither seeded nor read.
    static func bindStore(_ container: ModelContainer) {
        shared.configure(container: StoreBinding.ownersWhileLinked(container))
    }
}

#if !os(Android)
    extension DoseIntentLogger: StoreBound {
        static func bindStore(_ container: ModelContainer) {
            boundContainer = container
        }
    }
#endif

extension AppLanguageModel: StoreBound {
    static func bindStore(_ container: ModelContainer) {
        shared.modelContainer = container
    }
}

extension DoseNotificationManager: StoreBound {
    static func bindStore(_ container: ModelContainer) {
        modelContainer = container
    }
}

extension ActiveSessionManager: StoreBound {
    /// The previous profile's live doses go; ``AppLaunch`` recovers the new
    /// store's session once its passes have run.
    static func bindStore(_: ModelContainer) {
        shared.clearSession()
    }
}

extension JournalFilters: StoreBound {
    static func bindStore(_: ModelContainer) {
        shared.clear()
    }
}

extension DayResolveCache: StoreBound {
    static func bindStore(_: ModelContainer) {
        shared.clear()
    }
}

extension SearchHistoryStore: StoreBound {
    /// The list is kept per profile: the one on screen is read again.
    static func bindStore(_: ModelContainer) {
        shared.reloadFromDefaults()
    }
}

#if os(iOS)
    extension PhoneSyncCoordinator: StoreBound {
        /// Whose journal the watch reads its quick log from and logs into:
        /// the owner of the journal that is showing, whoever is active. While
        /// the decoy journal shows that is the decoy, so the wrist shows the
        /// decoy's recents and a dose logged there lands in the decoy.
        static func watchJournalID(directory: ProfileDirectory = .shared) -> UUID {
            directory.owner.id
        }

        static func bindStore(_ container: ModelContainer) {
            let directory = ProfileDirectory.shared
            let journal = watchJournalID(directory: directory)
            let owner = journal == directory.activeProfileID
                ? container
                : directory.container(for: journal, writable: true)
            shared.configure(container: owner ?? container, journal: owner == nil ? directory.activeProfileID : journal)
        }
    }
#endif
