import Foundation
import SwiftData

extension ProfileDirectory {
    /// Whether the owner's real journal exchanges with the owner's devices and the people it is
    /// shared with, on this device, now: in a build that syncs, while the user's own journal shows
    /// and the owner's profile or a linked profile is on screen. A linked profile keeps it running
    /// over the owner's store (``syncContainer``), so the mirror stays current and what the owner
    /// logs into it is sent. Sync never runs for the decoy or a local profile.
    var syncsOwnerJournal: Bool {
        SyncCoordinator.isConfigured && lens == .real && (activeProfile.isOwner || activeLinkedPerson != nil)
    }

    /// Whether the owner's synced journal is the one on screen: what the screens that edit the
    /// owner's sharing, devices and backups ask before they show.
    var showsSyncedOwnerJournal: Bool {
        syncsOwnerJournal && activeProfile.isOwner
    }

    /// The store sync runs over: the owner's own, whichever of the owner's profile or a linked
    /// profile is on screen. `nil` while the files cannot be read.
    var syncContainer: ModelContainer? {
        container(for: owner.id, writable: true)
    }

    /// The profiles of the people whose journals are shared with the owner: their mirrors, which
    /// the For chip and the profile switcher offer beside the owner's own profiles. Only the
    /// owner's real journal has any, and they stay listed while one of them is on screen.
    var linkedMirrors: [PiruProfile] {
        _ = linkedSharersRevision
        guard syncsOwnerJournal else { return [] }
        let sharers = SyncLinkedSharers.all
        return people.filter { sharers.contains($0.id) }.map(\.profile)
    }

    /// Whether `id` is a linked mirror.
    func isLinkedMirror(_ id: UUID) -> Bool {
        linkedMirrors.contains { $0.id == id }
    }

    /// The linked profiles the profile switcher lists and ``activate(_:)`` opens: the people who
    /// share their journal with the owner, whichever profile of the user's own journal is on
    /// screen. Opening one from a local profile starts sync over the owner's store, as opening
    /// it from the owner's does.
    var switchableLinkedProfiles: [PiruProfile] {
        _ = linkedSharersRevision
        guard SyncCoordinator.isConfigured, lens == .real else { return [] }
        let sharers = SyncLinkedSharers.all
        return people.filter { sharers.contains($0.id) }.map(\.profile)
    }
}
