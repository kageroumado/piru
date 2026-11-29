import SwiftData
import SwiftUI

extension EnvironmentValues {
    @Entry var profileDirectory: ProfileDirectory = .shared
}

/// Hands the active profile's store to everything below it, and rebuilds that
/// whole tree when the active profile changes: every `@Query`, `@State` and
/// view model is made again against the new store, so nothing on screen can
/// still show the previous person's journal.
///
/// Until the store is open, which waits for the device's first unlock after a
/// restart (``ProtectedData``), it shows the locked state in its place.
struct ProfileRoot<Content: View>: View {
    @Environment(\.profileDirectory) private var directory
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let container = directory.openedActiveContainer {
            content()
                .id(ProfileRootIdentity(profile: directory.activeProfileID, storeEpoch: directory.storeEpoch))
                .modelContainer(container)
        } else {
            JournalLockedView()
        }
    }
}

/// What the app shows if it is brought up before its journal could be read.
private struct JournalLockedView: View {
    var body: some View {
        ContentUnavailableView("Unlock to Open Your Journal", systemImage: "lock.fill")
    }
}

/// What the root is rebuilt on: another profile, or the same profile's store
/// opened again (after an unlock, when the journal is sealed).
private struct ProfileRootIdentity: Hashable {
    let profile: UUID
    let storeEpoch: Int
}
