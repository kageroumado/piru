import Foundation
import os

/// Pairing key rotation (``SyncPairingRotation``), run by the coordinator's linking pass with the
/// state it keeps; `Specs/sync-rework/pairing-rotation.md` has the design.
///
/// On the owner's side, once a device that held this device's pairing key leaves the owner's
/// journal, this device gives its pairing identity a new key, announces it to the people linked
/// with the owner, and keeps using with each person the key they hold until their device answers
/// under the new one (two phases per person). On the side of a person paired with the owner, it
/// takes an announcement signed by a device active in the owner's record, answers it, and undoes
/// one whose signer that record later shows removed.
///
/// Its calls run on the caller's actor; what reads profiles goes to the main actor.
nonisolated struct SyncPairingRotator: Sendable {
    /// This device's journal state.
    let members: SyncMembershipStore
    /// This device's identity in its own journal.
    let identity: SyncIdentity
    /// The profiles, ``ProfileDirectory/shared`` when `nil`.
    var directory: ProfileDirectory?
    var identities = ShareIdentityStore.shared
    var adopted = SyncAdoptedPairings.shared
    var acknowledgments = SyncPairingAcknowledgments.shared
    var rotations = SyncTakenRotations.shared
    var now: @Sendable () -> Int64 = { HybridClock.millis(Date()) }

    private static let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    @MainActor private var profiles: ProfileDirectory {
        directory ?? .shared
    }

    // MARK: The owner's side

    /// Rotates this device's pairing key when the owner's record holds a removed owner device this
    /// one sent, or set out to send, its pairings to (``SyncMembershipStore/pairingsReceivers``),
    /// and it has not rotated for it yet. A device never sent them never held this device's key.
    /// Waits while the decoy journal shows or the files cannot be read. Answers whether it rotated.
    func rotateIfOwed(own: SyncMembershipRecord.Resolved) async throws -> Bool {
        let removed = Set(own.members.values.filter { $0.removed && $0.person == own.owner }.map(\.device))
        let owed = removed.intersection(members.pairingsReceivers).subtracting(members.rotatedFor)
        guard !owed.isEmpty else { return false }
        let now = self.now()
        let outcome = try await MainActor.run { () throws -> Bool? in
            let profiles = self.profiles
            guard !profiles.owner.isDecoy, profiles.protectedData.isAvailable else { return nil }
            return try SyncLinkedMirror.rotateOwnerKey(
                directory: profiles, identities: identities, acknowledgments: acknowledgments, now: now,
            ) != nil
        }
        guard let rotated = outcome else { return false }
        try members.setRotated(for: owed)
        return rotated
    }

    /// Sends the acknowledgments this device knows its owner's people proved to each of the
    /// owner's other active devices that was not sent them as they are. What it knows unproved
    /// stays here (``SyncPairingAcknowledgments``).
    func shareAcknowledgments(own: SyncMembershipRecord.Resolved, transport: any SyncTransport) async throws {
        let others = own.active.map(\.device).filter { $0 != identity.device }.sorted()
        let proved = acknowledgments.proved
        guard !others.isEmpty, !proved.isEmpty else { return }
        let digest = try SyncPairingAcknowledgments.digest(proved)
        let owed = members.acknowledgedOwed(digest, to: others)
        guard !owed.isEmpty else { return }
        try await transport.send(SyncControlEnvelope.acknowledged(proved).encoded, to: owed)
        try members.acknowledgedSent(digest, to: owed)
    }

    /// Announces this device's rotated pairing key to the devices of each person paired under it
    /// who is not known to hold it and is linked with the owner: the journal is shared with them
    /// (their devices in the links record), or they share theirs (their record's active devices).
    /// Every copy is the one statement this device signed for the key; each device is sent it as
    /// ``SyncMembershipStore/rotationDue(_:now:)`` says.
    func announce(own: SyncMembershipRecord.Resolved, relay: SyncRelayTransport) async throws {
        guard let state = await MainActor.run(body: {
            SyncLinkedMirror.rotationState(directory: profiles, identities: identities, acknowledgments: acknowledgments)
        }), !state.waiting.isEmpty, let record = try members.record(for: own.journal)
        else { return }
        let links = members.links(for: own.journal).resolve(own)
        var recipients: [SyncDeviceID: SyncRelayTransport.Recipient] = [:]
        var people: [SyncDeviceID: UUID] = [:]
        for person in state.waiting {
            var devices = (links.people[person]?.activeDevices ?? []).map {
                SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
            }
            for link in members.linkedJournals where link.sharer == person {
                guard let sharer = try? members.record(for: link.journal)?.resolve() else { continue }
                devices += sharer.active.filter { $0.person == sharer.owner }.map {
                    SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
                }
            }
            for device in devices where device.device != identity.device {
                recipients[device.device] = device
                people[device.device] = person
            }
        }
        let now = self.now()
        let key = state.identity.publicKey.rawRepresentation
        let owed = members.rotationOwed(key, to: people, now: now)
        guard !owed.isEmpty else { return }
        let rotation = try signedRotation(state.identity, epoch: state.epoch, journal: own.journal)
        let envelope = try SyncControlEnvelope.rotation(.init(rotation: rotation, record: record)).encoded
        var told = Set(owed)
        do {
            try await relay.send(envelope, sealedFor: owed.compactMap { recipients[$0] })
        } catch let SyncRelayError.undelivered(full) {
            told.subtract(full)
        }
        try members.rotationSent(key, to: people.filter { told.contains($0.key) }, now: now)
    }

    /// The statement of `identity`'s key at `epoch` this device signed, signing and keeping it the
    /// first time.
    private func signedRotation(_ pairing: ShareIdentity, epoch: Int, journal: UUID) throws -> SyncPairingRotation {
        let key = pairing.publicKey.rawRepresentation
        if let kept = members.signedRotation, kept.identity == pairing.personID, kept.key == key, kept.epoch == epoch,
           kept.journal == journal, kept.device == identity.device {
            return kept
        }
        let rotation = try SyncPairingRotation(pairing: pairing, epoch: epoch, journal: journal, device: identity)
        try members.setSignedRotation(rotation)
        return rotation
    }

    /// Keeps, proved, that `peer` holds the owner's current key, and deletes the mailboxes they
    /// wrote to under the keys they held before; one that fails is deleted later by the device that
    /// paired them (``tidyRetiredKeys(relay:)``). Answers whether it was new.
    @discardableResult
    func recordAcknowledgment(of peer: SyncPairedPeer, relay: SyncRelayTransport) async throws -> Bool {
        guard try acknowledgments.record(peer.person, key: peer.identity.publicKey.rawRepresentation) else { return false }
        var deleted = members.deletedInboxes
        for earlier in peer.earlier {
            do {
                try await Self.inbox(peer.through(earlier), relay: relay)?.deleteMailbox()
                deleted.insert(SyncMembershipStore.deletedInbox(peer.person, key: earlier.publicKey.rawRepresentation))
            } catch {
                Self.log.error("Old link mailbox not deleted: \(String(describing: error), privacy: .public)")
            }
        }
        try members.setDeletedInboxes(deleted)
        return true
    }

    /// Deletes each link mailbox of a person paired here under a key the owner's identity was
    /// rotated out of and they no longer hold (an acknowledgment, or ``SyncPairingKeyring``'s
    /// deadline), then forgets the rotated-out keys nobody holds whose mailboxes are all gone.
    func tidyRetiredKeys(relay: SyncRelayTransport) async throws {
        let now = self.now()
        guard let state = await MainActor.run(body: {
            SyncLinkedMirror.retiredKeys(directory: profiles, identities: identities, acknowledgments: acknowledgments, now: now)
        }) else { return }
        let before = members.deletedInboxes
        var deleted = before
        var keeping = Set(state.people.map { $0.held })
        for person in state.people {
            for old in state.retired where old.publicKey.rawRepresentation != person.held {
                let name = SyncMembershipStore.deletedInbox(person.person, key: old.publicKey.rawRepresentation)
                guard !deleted.contains(name) else { continue }
                do {
                    let channel = SyncPairedPeer(person: person.person, key: person.key, name: "", identity: old)
                    try await Self.inbox(channel, relay: relay)?.deleteMailbox()
                    deleted.insert(name)
                } catch {
                    keeping.insert(old.publicKey.rawRepresentation)
                    Self.log.error("Old link mailbox not deleted: \(String(describing: error), privacy: .public)")
                }
            }
        }
        let gone = Set(state.retired.map(\.publicKey.rawRepresentation)).subtracting(keeping)
        deleted = deleted.filter { name in !gone.contains { name.hasSuffix("/" + $0.base64EncodedString()) } }
        if deleted != before {
            try members.setDeletedInboxes(deleted)
        }
        guard !gone.isEmpty else { return }
        try await MainActor.run {
            try SyncLinkedMirror.forgetRetiredKeys(keeping: keeping, directory: profiles, identities: identities)
        }
    }

    /// Lets announcements to the person whose own record, or the record of the journal they share
    /// with the owner, `record` is start over when they had stopped: their device was heard from.
    func restartAnnouncements(after record: SyncMembershipRecord, journal: UUID) throws {
        let person: UUID? = if let link = members.linked(record.journal) {
            link.sharer
        } else if let own = try members.record(for: journal)?.resolve() {
            members.links(for: journal).resolve(own).people.first { $0.value.follows == record.anchor }?.key
        } else {
            nil
        }
        guard let person else { return }
        try members.restartRotation(for: person, now: now())
    }

    /// The relay mailbox `peer` writes to under `peer.identity`, as a transport that reads it,
    /// reaching the relay as `relay` does.
    static func inbox(_ peer: SyncPairedPeer, relay: SyncRelayTransport) throws -> SyncRelayTransport? {
        guard let key = try peer.inboxKey() else { return nil }
        var inbox = SyncRelayTransport(
            base: relay.base,
            identity: SyncIdentity(device: relay.identity.device, signingKey: key, agreementKey: relay.identity.agreementKey),
            membership: SyncMembership(owner: relay.membership.owner),
        )
        inbox.session = relay.session
        inbox.retry = relay.retry
        inbox.clock = relay.clock
        inbox.clockOffset = relay.clockOffset
        return inbox
    }

    // MARK: The other person's side

    /// Takes a paired person's rotated pairing key from `sender`, one of their devices: their record
    /// it carries is merged into the copy this device follows (the journal they share with the
    /// owner, or the record the owner's share in force with them follows), rotations whose signer
    /// that record shows removed are undone (``revertForged()``), and this one is taken when the
    /// record holds `sender` and its signer active and it replaces the one taken before
    /// (``SyncPairingRotation/replaces(_:in:)``). The person's key is then theirs everywhere here,
    /// the mailbox they wrote to under the old one is deleted, and they are told over `relay` that
    /// this device holds the new one, as they are again for a resend of a rotation already taken.
    /// `journal` is the owner's own. Answers whether anything changed.
    func take(
        _ announcement: SyncPairingRotation.Announcement, from sender: SyncDeviceID, journal: UUID, relay: SyncRelayTransport?,
    ) async throws -> Bool {
        let rotation = announcement.rotation, record = announcement.record
        guard record.journal == rotation.journal, record.journal != journal else { return false }
        var changed: Bool
        if let link = members.linked(record.journal) {
            guard link.sharer == rotation.identity else { return false }
            changed = try members.merge(record, identity: identity)
        } else {
            guard let own = try members.record(for: journal)?.resolve(),
                  let person = members.links(for: journal).resolve(own).people[rotation.identity],
                  person.scope != nil, person.follows == record.anchor
            else { return false }
            changed = try members.takeFollowed(record)
        }
        changed = try await revertForged() || changed
        guard let resolved = try followed(journal: record.journal, anchor: record.anchor)?.resolve(),
              resolved.members[sender]?.person == resolved.owner, resolved.isActive(sender)
        else { return changed }
        let held = rotations.rotation(for: rotation.identity)
        if rotation.replaces(held, in: resolved) {
            let rekeyed = try await MainActor.run {
                try SyncLinkedMirror.rekey(rotation.identity, to: rotation.key, directory: profiles, adopted: adopted)
            }
            guard let rekeyed else { return changed }
            try rotations.take(rotation, previous: rekeyed.previous, replacing: rekeyed.replaced, anchor: record.anchor)
            Self.log.notice("Took a paired person's rotated pairing key")
            changed = true
            if let relay {
                await forgetOldInboxes(of: rotation.identity, replaced: rekeyed.replaced, relay: relay)
            }
        } else if held.map({ !$0.sameStatement(as: rotation) }) ?? true {
            return changed
        }
        if let relay {
            await tellHolds(rotation, relay: relay)
        }
        return changed
    }

    /// The owner's record a rotation of `journal` is checked against: the journal's own record when
    /// it is shared with this device's owner, else the followed record under `anchor`.
    private func followed(journal: UUID, anchor: String) throws -> SyncMembershipRecord? {
        if members.linked(journal) != nil {
            return try members.record(for: journal)
        }
        return members.followedRecord(anchor: anchor)
    }

    /// Undoes each rotation taken whose signer the owner's record here now shows removed, and puts
    /// back the key it replaced (``SyncTakenRotations/standing(_:record:)``): a device removed from
    /// the owner's journal could sign one before its removal reached this device, for any of the
    /// owner's identities. Waits while the decoy journal shows. Answers whether anything changed.
    func revertForged() async throws -> Bool {
        var changed = false
        for (person, steps) in try rotations.steps() {
            let standing = SyncTakenRotations.standing(steps) { step in
                try? followed(journal: step.rotation.journal, anchor: step.anchor)?.resolve()
            }
            guard standing.kept != steps else { continue }
            if let restore = standing.restore {
                let rekeyed = try await MainActor.run {
                    try SyncLinkedMirror.rekey(person, to: restore, directory: profiles, adopted: adopted)
                }
                guard rekeyed != nil else { continue }
            }
            try rotations.set(standing.kept, for: person)
            Self.log.notice("Undid a pairing key rotation its owner's journal removed the signer of")
            changed = true
        }
        return changed
    }

    /// Sends `rotation`'s owner word, through the mailbox of the new key, that this device holds it.
    private func tellHolds(_ rotation: SyncPairingRotation, relay: SyncRelayTransport) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers(
            directory: profiles, identities: identities, adopted: adopted, acknowledgments: acknowledgments, rotations: rotations,
        ) }
        guard let peer = peers.first(where: { $0.person == rotation.identity && $0.key == rotation.key }), let key = peer.publicKey
        else { return }
        do {
            guard let mailbox = try peer.outboxMailbox() else { return }
            let blob = try SyncPersonLink.seal(.holds(.init(key: rotation.key)), from: peer.identity, to: peer.person, key: key)
            try await relay.send(blob: blob, toMailboxes: [mailbox])
        } catch {
            Self.log.error("Rotation not acknowledged: \(String(describing: error), privacy: .public)")
        }
    }

    /// Deletes the mailboxes `person` wrote to under the keys of theirs a rotation `replaced`.
    ///
    /// Deleted at once, unread: what waits there was sealed under a key the departed device holds,
    /// which can seal in the owner's name, so nothing in it can be taken. A rotation undone later
    /// finds them empty, and loses what the owner sent there before it was taken; the owner's
    /// devices send an unanswered invite again a day later.
    private func forgetOldInboxes(of person: UUID, replaced: [Data], relay: SyncRelayTransport) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers(
            directory: profiles, identities: identities, adopted: adopted, acknowledgments: acknowledgments, rotations: rotations,
        ) }
        guard let peer = peers.first(where: { $0.person == person }) else { return }
        for key in replaced {
            do {
                let old = SyncPairedPeer(person: person, key: key, name: peer.name, identity: peer.identity)
                try await Self.inbox(old, relay: relay)?.deleteMailbox()
            } catch {
                Self.log.error("Old link mailbox not deleted: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
