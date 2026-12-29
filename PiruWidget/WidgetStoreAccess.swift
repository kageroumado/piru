import Foundation
import SwiftData

/// Shared access to the canonical app-group SwiftData store for the widget
/// timeline providers and the interactive Take-Med intents.
///
/// Three guarantees, each guarding the user's data. The first exists because a
/// widget that races the app on first launch could otherwise create an empty
/// store that the app then adopts.
/// 1. The store is never created from this process — if the file doesn't
///    exist yet, the widget renders its empty state instead. This holds for
///    BOTH open modes below.
/// 2. The store opens with the full shared ``PiruSchema/models`` — a subset
///    would make SwiftData migrate the store: a read-only open fails (empty
///    widget), a writable one drops every table the subset omits.
/// 3. Timeline providers open read-only (`allowsSave: false`) with CloudKit
///    mirroring disabled, so a mere render can never mutate the canonical
///    file. Only the explicit user action of tapping a Take button (via
///    ``makeWritableContainer()``) is allowed to write, and it only ever
///    inserts rows — it never deletes or rewrites existing data.
enum WidgetStoreAccess {
    static let appGroupID = AppIdentity.appGroup

    /// Opens the canonical store read-only, or returns `nil` when the app
    /// group is unavailable, the store file doesn't exist yet, or the open
    /// fails.
    static func makeContainer(expectedStore: String? = nil) -> ModelContainer? {
        openStore(allowsSave: false, expectedStore: expectedStore)
    }

    /// Opens the canonical store for interactive intents, which insert a
    /// `DoseEntry` on the user's explicit tap. Same never-create guard as
    /// ``makeContainer(expectedStore:)``.
    static func makeWritableContainer(expectedStore: String? = nil) -> ModelContainer? {
        openStore(allowsSave: true, expectedStore: expectedStore)
    }

    static func activeStoreName() -> String? {
        activeStoreURL()?.lastPathComponent
    }

    /// The active profile's store (``ProfileRegistry``): the widgets show, and
    /// a Take tap writes into, the journal the app has open.
    private static func openStore(allowsSave: Bool, expectedStore: String? = nil) -> ModelContainer? {
        guard let storeURL = activeStoreURL(),
              expectedStore == nil || storeURL.lastPathComponent == expectedStore,
              FileManager.default.fileExists(atPath: storeURL.path)
        else { return nil }
        let config = ModelConfiguration(url: storeURL, allowsSave: allowsSave, cloudKitDatabase: .none)
        return try? ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    private static func activeStoreURL() -> URL? {
        guard let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID,
        ) else { return nil }
        return ProfileRegistry.activeStoreURL(directory: groupURL)
    }
}
