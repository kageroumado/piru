import Foundation
import os

/// Pairing key rotation (``SyncPairingRotation``): once a device that held this device's pairing
/// key leaves the owner's journal, this device gives its pairing identity a new key, tells the
/// people linked with the owner, and keeps using the old keys with each person until their device
/// answers that it holds the new one (two phases per person; `Specs/sync-rework/pairing-rotation.md`).
///
/// - Each device rotates only its own identity, the one its pairings carry to the owner's other
///   devices, which take the new key with its next list (``SyncPairing/keys``).
/// - The announcement goes sealed to the device keys of the people linked with the owner in either
///   direction, which the departed device can neither read nor swallow, and is taken only when the
///   owner's record as the person's device follows it holds its signer active.
/// - The person's device answers through the new key's mailbox (``SyncPersonLink/Holds``); an owner
///   device that opens anything there from them records it (``SyncPairingAcknowledgments``) and
///   tells the others.
extension SyncCoordinator {
    /// An announcement not acknowledged this long is sent again.
    private static let rotationResendMillis: Int64 = 6 * 3600 * 1000

    // MARK: The owner's side

    /// Rotates this device's pairing key when the owner's record holds a removed owner device this
    /// one ever sent its pairings to, and has not rotated for it yet. A device never sent them
    /// never held this device's key.
    func rotatePairingKeyIfOwed(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let removed = Set(own.members.values.filter { $0.removed && $0.person == own.owner }.map(\.device))
        let owed = removed.intersection(running.members.pairingsReceivers).subtracting(running.members.rotatedFor)
        guard !owed.isEmpty, await MainActor.run(body: { !ProfileDirectory.shared.owner.isDecoy }) else { return }
        do {
            if try await MainActor.run(body: { try SyncLinkedMirror.rotateOwnerKey() }) != nil {
                log.notice("Pairing key rotated after a device left")
            }
            try running.members.setRotated(for: owed)
            passAgain = true
        } catch {
            log.error("Pairing key not rotated: \(String(describing: error), privacy: .public)")
        }
    }

    /// Sends the acknowledgments known here to each of the owner's other active devices that was
    /// not sent them as they are.
    func shareAcknowledgments(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let others = own.active.map(\.device).filter { $0 != running.identity.device }.sorted()
        let acknowledgments = SyncPairingAcknowledgments.shared.all
        guard !others.isEmpty, !acknowledgments.isEmpty else { return }
        do {
            let digest = try SyncPairingAcknowledgments.digest(acknowledgments)
            let owed = running.members.acknowledgedOwed(digest, to: others)
            guard !owed.isEmpty else { return }
            try await running.transport.send(SyncControlEnvelope.acknowledged(acknowledgments).encoded, to: owed)
            try running.members.acknowledgedSent(digest, to: owed)
        } catch {
            log.error("Acknowledgments not shared: \(String(describing: error), privacy: .public)")
        }
    }

    /// Announces this device's rotated pairing key to the devices of each person paired under it
    /// who has not acknowledged it and is linked with the owner: the journal is shared with them
    /// (their devices in the links record), or they share theirs (their record's active devices).
    /// Each device is sent it once, and again every ``rotationResendMillis`` until acknowledged.
    func announceRotation(_ running: Running, own: SyncMembershipRecord.Resolved, relay: SyncRelayTransport) async {
        guard let rotated = await MainActor.run(body: { SyncLinkedMirror.rotatedOwnerKey() }),
              let pairings = await MainActor.run(body: { SyncLinkedMirror.ownPairings() }),
              let record = try? running.members.record(for: own.journal)
        else { return }
        let waiting = pairings.filter { $0.keys != nil }.map(\.person)
        guard !waiting.isEmpty else { return }
        let links = running.members.links(for: own.journal).resolve(own)
        var recipients: [SyncDeviceID: SyncRelayTransport.Recipient] = [:]
        for person in waiting {
            for device in links.people[person]?.activeDevices ?? [] {
                recipients[device.device] = .init(device: device.device, signingKey: device.signingKey, agreementKey: device.agreementKey)
            }
            for link in running.members.linkedJournals where link.sharer == person {
                guard let sharer = try? running.members.record(for: link.journal)?.resolve() else { continue }
                for member in sharer.active where member.person == sharer.owner {
                    recipients[member.device] = .init(device: member.device, signingKey: member.signingKey, agreementKey: member.agreementKey)
                }
            }
        }
        recipients[running.identity.device] = nil
        let key = rotated.identity.publicKey.rawRepresentation
        let owed = running.members.rotationOwed(key, to: recipients.keys.sorted(), now: Self.now, resend: Self.rotationResendMillis)
        guard !owed.isEmpty else { return }
        do {
            let rotation = try SyncPairingRotation(
                pairing: rotated.identity, epoch: rotated.epoch, journal: own.journal, device: running.identity,
            )
            let envelope = try SyncControlEnvelope.rotation(.init(rotation: rotation, record: record)).encoded
            var told = Set(owed)
            do {
                try await relay.send(envelope, sealedFor: owed.compactMap { recipients[$0] })
            } catch let SyncRelayError.undelivered(full) {
                told.subtract(full)
            }
            try running.members.rotationSent(key, to: told.sorted(), now: Self.now)
        } catch {
            log.error("Rotation not announced: \(String(describing: error), privacy: .public)")
        }
    }

    /// Records that `peer` holds the owner's current key, and deletes the mailboxes they wrote to
    /// under the keys it replaced: no owner device reads them again.
    func recordAcknowledgment(of peer: SyncPairedPeer, running: Running, relay: SyncRelayTransport) async throws {
        guard try SyncPairingAcknowledgments.shared.record(peer.person, key: peer.identity.publicKey.rawRepresentation) else { return }
        for identity in peer.earlier {
            try await linkInbox(peer.through(identity), running: running, relay: relay)?.deleteMailbox()
        }
        passAgain = true
    }

    // MARK: The other person's side

    /// Takes a paired person's rotated pairing key from `sender`, one of their devices: their record
    /// it carries is merged into the copy this device follows (the journal they share with the
    /// owner, or the record the owner's share with them follows), and the rotation is taken when
    /// that record holds its signer active and it replaces the one taken before
    /// (``SyncPairingRotation/replaces(_:in:)``). The person's key is then theirs everywhere here,
    /// the mailbox they wrote to under the old one is deleted, and they are told this device holds
    /// the new one, as they are again for a rotation already taken. Answers whether anything changed.
    func takeRotation(
        _ announcement: SyncPairingRotation.Announcement, from sender: SyncDeviceID, running: Running,
    ) async throws -> Bool {
        let rotation = announcement.rotation, record = announcement.record
        let journal = running.engine.replica.journal
        guard record.journal == rotation.journal, record.journal != journal else { return false }
        var changed = false
        let followed: SyncMembershipRecord?
        if let link = running.members.linked(record.journal), link.sharer == rotation.identity {
            changed = try running.members.merge(record, identity: running.identity)
            followed = try running.members.record(for: record.journal)
        } else {
            guard let own = try running.members.record(for: journal)?.resolve(),
                  running.members.links(for: journal).resolve(own).people[rotation.identity]?.follows == record.anchor
            else { return false }
            changed = try running.members.takeFollowed(record)
            followed = running.members.followedRecord(anchor: record.anchor)
        }
        guard let resolved = try followed?.resolve(), resolved.members[sender]?.person == resolved.owner,
              resolved.isActive(sender)
        else { return changed }
        let taken = SyncTakenRotations.shared
        let held = taken.rotation(for: rotation.identity)
        if rotation.replaces(held, in: resolved) {
            let replaced = try await MainActor.run { try SyncLinkedMirror.rekey(rotation.identity, to: rotation.key) }
            try taken.take(rotation, replacing: replaced)
            log.notice("Took a paired person's rotated pairing key")
            changed = true
            await forgetOldInboxes(of: rotation.identity, replaced: replaced, running: running)
        } else if held != rotation {
            return changed
        }
        await tellHolds(rotation, running: running)
        return changed
    }

    /// Sends `rotation`'s owner word, through the mailbox of the new key, that this device holds it.
    private func tellHolds(_ rotation: SyncPairingRotation, running: Running) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers() }
        guard let relay = running.transport as? SyncRelayTransport,
              let peer = peers.first(where: { $0.person == rotation.identity && $0.key == rotation.key }),
              let key = peer.publicKey
        else { return }
        do {
            guard let mailbox = try peer.outboxMailbox() else { return }
            let blob = try SyncPersonLink.seal(.holds(.init(key: rotation.key)), from: peer.identity, to: peer.person, key: key)
            try await relay.send(blob: blob, toMailboxes: [mailbox])
        } catch {
            log.error("Rotation not acknowledged: \(String(describing: error), privacy: .public)")
        }
    }

    /// Deletes the mailboxes `person` wrote to under the keys of theirs a rotation `replaced`.
    private func forgetOldInboxes(of person: UUID, replaced: [Data], running: Running) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers() }
        guard let relay = running.transport as? SyncRelayTransport, let peer = peers.first(where: { $0.person == person }) else { return }
        for key in replaced {
            do {
                let old = SyncPairedPeer(person: person, key: key, name: peer.name, identity: peer.identity)
                try await linkInbox(old, running: running, relay: relay)?.deleteMailbox()
            } catch {
                log.error("Old link mailbox not deleted: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
