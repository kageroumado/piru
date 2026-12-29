import CryptoKit
import Foundation
import os
import SwiftData

/// A journal another person shares with the owner, as it runs on this device: the link and the
/// engine that mirrors the sharer's journal into their profile's store.
nonisolated struct LinkedRunning {
    let link: SyncLinkedJournal
    let engine: SyncEngine
}

/// What Sharing ▸ People and a paired person's page show of linking.
nonisolated struct SyncLinkedStatus: Equatable, Sendable {
    /// The people the owner's journal is shared with, or was, by pairing person id.
    var shares: [UUID: SyncLinksRecord.Share] = [:]
    /// The invites the owner sent that nobody has answered yet, by person.
    var pending: [UUID: SyncPendingInvite] = [:]
    /// The journals shared with the owner.
    var linked: [SyncLinkedJournal] = []
    /// The owner's devices, which Sharing counts.
    var ownerDevices = 0

    /// The people the owner's journal is shared with now, by pairing id.
    var sharedWith: [UUID] {
        shares.filter { $0.value.scope != nil }.keys.sorted { $0.uuidString < $1.uuidString }
    }

    /// The people whose journals this device reads.
    var sharers: Set<UUID> {
        Set(linked.map(\.sharer))
    }

    /// What `person` sees of the owner's journal, counting an invite they have not received yet.
    func sees(_ person: UUID) -> SyncShareScope? {
        shares[person]?.scope ?? pending[person]?.scope
    }
}

/// Linked people (relay protocol, "Linked people"): sharing the owner's journal with a paired
/// person, and mirroring the journals paired people share with the owner.
///
/// - The sharer signs a `share` naming the person's pairing id and scope into the journal's
///   links record (``SyncLinksRecord``), and sends an invite through the mailbox only the two
///   paired devices can name (``SyncPersonLink``). The person's paired device installs the link,
///   empties the sharer's profile store for the mirror, answers with its own journal's record,
///   signed, and tells the owner's other devices (``SignedSyncLinkNotice``). The owner device that
///   takes the answer shares again, following that record, and becomes the person's steward,
///   which admits the devices that record holds (``SyncLinkedFollow``).
/// - A reader device sends its own journal's record to the sharer's devices whenever it changes,
///   and the steward keeps the person's devices in step with it. The sharer's devices send each
///   reader device the sharer's membership record and the part of the links record about its
///   person. A reader device seals what it logs into the mirror to the sharer's devices and its
///   own.
/// - `stop` ends it: the reader keeps what it wrote as a local profile and forgets the rest. A
///   reader that leaves (``SyncLinkedLeave``) ends it the same way and has the sharer stop.
/// - Each owner device sends the others the pairings it made (``SyncAdoptedPairings``), so every
///   owner device reads and writes the link mailboxes of every pairing, and any can take over as
///   a person's steward.
extension SyncCoordinator {
    /// How often a pass reads the mailboxes paired people write to.
    private static let linkPollMillis: Int64 = 60000
    /// An invite unanswered this long is sent again, before the relay drops the first.
    private static let inviteResendMillis: Int64 = 20 * 3600 * 1000

    enum LinkingError: Error, Equatable {
        /// Sync is off, runs through no relay, or has no journal on this device.
        case notRunning
        /// Sync was turned on for a share and waits for the person's answer to
        /// ``SyncCoordinator/accountMerge`` before it starts.
        case awaitsMerge
        /// This device holds no pairing with the person, its own or another owner device's.
        case notPaired
    }

    // MARK: Engines

    /// An engine for each journal shared with the owner, kept from the last pass or made, each
    /// over its sharer's store and under the membership its records say now.
    func linkedEngines(_ running: Running) async -> [UUID: LinkedRunning] {
        guard let stateDirectory = lastStart?.stateDirectory else { return [:] }
        var engines: [UUID: LinkedRunning] = [:]
        for link in running.members.linkedJournals {
            guard let membership = running.members.linkedMembership(link) else { continue }
            if let existing = running.linked[link.journal] {
                existing.engine.membership = membership
                engines[link.journal] = existing
                continue
            }
            guard let container = await MainActor.run(body: { SyncLinkedMirror.container(for: link) }) else { continue }
            do {
                let state = try SyncStateStore(url: Self.stateFile("state.sqlite", journal: link.journal, in: stateDirectory))
                let engine = SyncEngine(
                    container: container, state: state, codec: running.identity.codec, membership: membership,
                    journal: link.journal, device: running.identity.device,
                )
                try engine.recover(now: Self.now)
                engines[link.journal] = LinkedRunning(link: link, engine: engine)
            } catch {
                log.error("Linked journal not started: \(String(describing: error), privacy: .public)")
            }
        }
        return engines
    }

    /// The devices the transport opens envelopes from: the owner's journal's and those of every
    /// journal shared with the owner. A device is retired only when it is retired in all of them.
    nonisolated static func opening(_ own: SyncMembership, linked: [UUID: LinkedRunning]) -> SyncMembership {
        var opening = own
        for entry in linked.values {
            for (device, member) in entry.engine.membership.devices {
                if let known = opening.devices[device] {
                    if known.retired, !member.retired {
                        opening.devices[device]?.retired = false
                    }
                } else {
                    opening.devices[device] = member
                }
            }
        }
        return opening
    }

    /// The engine `envelope` is for, by the journal it names: the owner's, or one shared with the
    /// owner. `nil` for a journal this device no longer mirrors.
    nonisolated static func engine(for envelope: Data, own: SyncEngine, linked: [UUID: LinkedRunning]) -> SyncEngine? {
        guard !linked.isEmpty, let journal = SyncEnvelopeJournal.journal(of: envelope),
              journal != own.replica.journal
        else { return own }
        return linked[journal]?.engine
    }

    /// Tells the screens what a step wrote into a sharer's store.
    func announceLinked(_ engine: SyncEngine) async {
        let changes = engine.takeStoreChanges()
        guard changes.changed, let sharer = running?.linked[engine.replica.journal]?.link.sharer else { return }
        await MainActor.run {
            if !changes.deleted.isEmpty {
                AppNavigator.shared.closeJournalRecords(naming: changes.deleted)
            }
            DoseLogService.shared.changed(in: sharer)
            LaunchPassGate.recordArrivals(in: sharer)
            SharedExperienceStore.shared.invalidate()
        }
    }

    // MARK: Control

    /// Takes a control envelope about linking from `sender`: the records of a journal shared with
    /// the owner, the own record of a person the owner's journal follows (``SyncLinkedFollow``),
    /// the owner's links record from another owner device, another owner device's word of a new
    /// link or its pairings (``SyncAdoptedPairings``), a reader's leave (``SyncLinkedLeave``), a
    /// paired person's pairing key rotation (``SyncPairingRotation``), or the acknowledgments of
    /// the owner's own (``SyncPairingAcknowledgments``).
    /// The owner's links record brings tombstones only from an active owner device, and a shared
    /// journal's links record only from one of its sharer's active devices, since it replaces the
    /// other readers' parts kept; over the relay a part without a sender is refused, and only a
    /// folder transport, which names no sender, takes one. Pairings and a leave are taken over the
    /// relay alone, from the sender it authenticated. Answers whether anything changed.
    func takeLinked(_ control: SyncControlEnvelope?, from sender: SyncDeviceID?, running: Running) async -> Bool {
        let journal = running.engine.replica.journal
        do {
            switch control {
            case let .membership(record) where record.journal != journal:
                let changed: Bool
                if running.members.linked(record.journal) != nil {
                    changed = try running.members.merge(record, identity: running.identity)
                } else {
                    guard followedAnchors(running).contains(record.anchor) else { return false }
                    changed = try running.members.takeFollowed(record)
                }
                guard changed else { return false }
                // The record is merged whatever becomes of the rotations it drops.
                do {
                    _ = try rotator(running).revertForged()
                } catch {
                    log.error("Rotations of a removed signer not dropped: \(String(describing: error), privacy: .public)")
                }
                return true
            case let .links(links) where links.journal == journal:
                guard let own = try running.members.record(for: journal)?.resolve() else { return false }
                let fromOwner = sender.map { own.members[$0]?.person == own.owner && own.isActive($0) } ?? false
                var kept = running.members.links(for: journal)
                guard kept.merge(links, own: own, takingTombstones: fromOwner) else { return false }
                try running.members.saveLinks(kept)
                return true
            case let .links(links):
                guard let link = running.members.linked(links.journal),
                      let sharer = try running.members.record(for: links.journal)?.resolve(),
                      sender.map({ sharer.members[$0]?.person == sharer.owner && sharer.isActive($0) })
                      ?? !(running.transport is SyncRelayTransport)
                else { return false }
                return try running.members.mergeLinked(links, link: link)
            case let .linked(signed):
                guard let own = try running.members.record(for: journal)?.resolve(), let notice = signed.open(own: own) else {
                    return false
                }
                return await installLink(notice.link, record: notice.record, links: notice.links, running: running)
            case let .pairings(pairings):
                guard running.transport is SyncRelayTransport, let own = try running.members.record(for: journal)?.resolve() else {
                    return false
                }
                return try SyncAdoptedPairings.shared.take(pairings, from: sender, own: own)
            case let .rotation(announcement):
                guard let sender, let relay = running.transport as? SyncRelayTransport else { return false }
                return try await rotator(running).take(announcement, from: sender, journal: journal, relay: relay)
            case let .acknowledged(acknowledgments):
                guard let sender, running.transport is SyncRelayTransport,
                      let own = try running.members.record(for: journal)?.resolve(),
                      own.members[sender]?.person == own.owner, own.isActive(sender)
                else { return false }
                let before = try Set(SyncPairingAcknowledgments.shared.proved())
                guard try SyncPairingAcknowledgments.shared.take(acknowledgments) else { return false }
                let rotated = await MainActor.run { ShareIdentityStore.shared.epoch(for: ProfileDirectory.shared.owner.id) > 0 }
                if rotated {
                    let newlyProved = try Set(SyncPairingAcknowledgments.shared.proved().filter { !before.contains($0) }.map(\.person))
                    try? running.members.forgetCardsSent(to: newlyProved)
                }
                return true
            case let .leave(leave) where leave.journal == journal:
                guard let sender, running.transport is SyncRelayTransport,
                      let own = try running.members.record(for: journal)?.resolve()
                else { return false }
                var links = running.members.links(for: journal)
                guard SyncLinkedFollow.leave(leave.person, from: sender, links: &links, own: own, by: running.identity, now: Self.now) else {
                    return false
                }
                try running.members.saveLinks(links)
                try running.members.setPendingInvite(nil, for: leave.person)
                return true
            default:
                return false
            }
        } catch {
            log.error("Linked control not taken: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// The anchors of the people's own records the owner's journal follows: what the share in
    /// force names for each person it is shared with now (``SyncLinksRecord``, rule 3).
    func followedAnchors(_ running: Running) -> Set<String> {
        let journal = running.engine.replica.journal
        guard let own = try? running.members.record(for: journal)?.resolve() else { return [] }
        return Set(running.members.links(for: journal).resolve(own).people.values.filter { $0.scope != nil }.compactMap(\.follows))
    }

    /// Installs a journal shared with the owner and readies its mirror, or merges its records when
    /// the link is here already. Answers whether anything changed.
    private func installLink(
        _ link: SyncLinkedJournal, record: SyncMembershipRecord, links: SyncLinksRecord, running: Running,
    ) async -> Bool {
        guard link.journal != running.engine.replica.journal, record.journal == link.journal,
              let resolved = try? record.resolve(), links.resolve(resolved).people[link.me]?.scope != nil
        else { return false }
        if running.members.linked(link.journal) != nil {
            let merged = (try? running.members.merge(record, identity: running.identity)) ?? false
            return ((try? running.members.mergeLinked(links, link: link)) ?? false) || merged
        }
        do {
            guard try running.members.installLinked(link, record: record, links: links) else { return false }
            try await MainActor.run { try SyncLinkedMirror.startMirror(link) }
            return true
        } catch {
            log.error("Linked journal not installed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // MARK: The pass

    /// Linking's share of a pass: shows the sharers this device holds its key, rotates this
    /// device's pairing key once a device it sent it to left the journal, keeps the people this
    /// device is steward of in step with their own records, sends the owner's own record to the
    /// journals shared with the owner, tells the owner's other devices of links, of this device's
    /// pairings and of who holds which pairing key, tells the people linked with the owner of a
    /// rotated key, sends the hellos it owes and the owner's card to the people paired here,
    /// tells sharers the owner left, ends what was stopped, and reads the paired people's
    /// mailboxes and the hello mailbox once a minute, or at once when a listener heard something
    /// arrive (``listenToPeopleUntilStopped()``).
    func linkedPass(_ running: Running) async {
        guard let relay = running.transport as? SyncRelayTransport,
              let own = try? running.members.record(for: running.engine.replica.journal)?.resolve(),
              own.members[running.identity.device]?.person == own.owner, own.isActive(running.identity.device)
        else { return }
        signPresence(running)
        await rotatePairingKeyIfOwed(running, own: own)
        forgetPairingsOfRemovedDevices(own: own)
        await followLinkedPeople(running, own: own)
        await sendOwnRecordToSharers(running)
        await tellOwnDevicesOfLinks(running, own: own)
        await sharePairings(running, own: own)
        await tellOfRotation(running, own: own, relay: relay)
        await sendHellos(running, relay: relay)
        await sendPersonCards(running, relay: relay)
        await tellLeft(running, relay: relay)
        await endStoppedLinks(running)
        guard Self.now - linkPolledAt >= Self.linkPollMillis else { return }
        linkPolledAt = Self.now
        await readLinkMailboxes(running, relay: relay, own: own)
        await readHellosInPass(running)
        do {
            try await rotator(running).tidyRetiredKeys(relay: relay)
        } catch {
            log.error("Rotated-out pairing keys not tidied: \(String(describing: error), privacy: .public)")
        }
    }

    /// Pairing key rotation for this device's linking (``SyncPairingRotator``).
    func rotator(_ running: Running) -> SyncPairingRotator {
        SyncPairingRotator(members: running.members, identity: running.identity)
    }

    /// Lets announcements of this device's rotated pairing key start over to the people waiting
    /// for it whose devices are among `senders`, the devices the relay authenticated this pass's
    /// envelopes from, a batch of a journal linked with the owner's included
    /// (``SyncPairingRotator/heard(from:own:)``).
    func heardFrom(_ senders: Set<SyncDeviceID>, running: Running) async {
        guard !senders.isEmpty, running.transport is SyncRelayTransport,
              let own = try? running.members.record(for: running.engine.replica.journal)?.resolve(),
              own.isActive(running.identity.device)
        else { return }
        do {
            try await rotator(running).heard(from: senders, own: own)
        } catch {
            log.error("Rotation announcements not restarted: \(String(describing: error), privacy: .public)")
        }
    }

    /// Rotates this device's pairing key once a device it sent it to left the journal, and drops
    /// a rotation of a paired person's taken from a device their journal has since removed.
    private func rotatePairingKeyIfOwed(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let rotator = self.rotator(running)
        do {
            if try await rotator.rotateIfOwed(own: own) {
                log.notice("Pairing key rotated after a device left")
                passes.again = true
            }
            if try rotator.revertForged() {
                passes.again = true
            }
        } catch {
            log.error("Pairing key not rotated: \(String(describing: error), privacy: .public)")
        }
    }

    /// Tells the owner's other devices who holds which pairing key, and the people linked with the
    /// owner of this device's rotated key.
    private func tellOfRotation(_ running: Running, own: SyncMembershipRecord.Resolved, relay: SyncRelayTransport) async {
        let rotator = self.rotator(running)
        do {
            try await rotator.shareAcknowledgments(own: own, transport: running.transport)
        } catch {
            log.error("Acknowledgments not shared: \(String(describing: error), privacy: .public)")
        }
        do {
            try await rotator.announce(own: own, relay: relay)
        } catch {
            log.error("Rotation not announced: \(String(describing: error), privacy: .public)")
        }
    }

    /// Forgets the pairings taken from owner devices the journal has since removed
    /// (``SyncAdoptedPairings/prune(own:)``), so a removed device's people stop being followed
    /// and sent to from here.
    private func forgetPairingsOfRemovedDevices(own: SyncMembershipRecord.Resolved) {
        do {
            if try SyncAdoptedPairings.shared.prune(own: own) {
                log.notice("Forgot the pairings of a removed device")
            }
        } catch {
            log.error("Pairings of a removed device not forgotten: \(String(describing: error), privacy: .public)")
        }
    }

    /// Signs this device's `present` into its own record once a journal is shared with the owner:
    /// what a sharer's steward asks of a device before admitting it.
    private func signPresence(_ running: Running) {
        guard !running.members.linkedJournals.isEmpty,
              var record = try? running.members.record(for: running.engine.replica.journal)
        else { return }
        do {
            if try record.present(by: running.identity, now: Self.now) {
                try running.members.save(record)
            }
        } catch {
            log.error("Presence not signed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Keeps the devices of each person this device is steward of in step with their own record
    /// (``SyncLinkedFollow``), skipping a person whose links, followed and membership records are
    /// all as they were last time, shares what that signed, and sends each followed record this
    /// device took something new into on to the owner's other devices, so a device that becomes
    /// steward follows from the same.
    private func followLinkedPeople(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let journal = running.engine.replica.journal
        guard let record = try? running.members.record(for: journal) else { return }
        var links = running.members.links(for: journal)
        let resolved = links.resolve(own)
        var changed = false
        for person in resolved.people.values where person.scope != nil && person.steward == running.identity.device {
            let followed = person.follows.flatMap(running.members.followedRecord(anchor:))
            let digests = links.digest + SyncMembershipStore.digest(record) + (followed.map(SyncMembershipStore.digest) ?? Data())
            guard followedFrom[person.person] != digests else { continue }
            changed = SyncLinkedFollow.follow(
                person.person, links: &links, own: own, followed: followed, by: running.identity, now: Self.now,
            ) || changed
            followedFrom[person.person] = links.digest + SyncMembershipStore.digest(record)
                + (followed.map(SyncMembershipStore.digest) ?? Data())
        }
        if changed {
            do {
                try running.members.saveLinks(links)
                try await SyncMembershipGossip.share(
                    journal: journal, members: running.members, identity: running.identity, transport: running.transport,
                )
            } catch {
                log.error("Linked devices not followed: \(String(describing: error), privacy: .public)")
            }
            passes.again = true
        }
        let others = own.active.map(\.device).filter { $0 != running.identity.device }.sorted()
        let anchors = Set(resolved.people.values.compactMap(\.follows))
        for followedRecord in running.members.followedRecords where anchors.contains(followedRecord.anchor) {
            let owed = running.members.followedOwed(followedRecord, to: others)
            guard !owed.isEmpty else { continue }
            do {
                try await running.transport.send(SyncControlEnvelope.membership(followedRecord).encoded, to: owed)
                try running.members.followedShared(followedRecord, with: owed)
            } catch {
                log.error("Followed record not shared: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Sends the owner's own record to each of the sharer's devices of each journal shared with
    /// the owner that has not had it as it is: what the owner's steward there follows to keep the
    /// owner's devices in that journal. It holds the owner's own devices alone.
    private func sendOwnRecordToSharers(_ running: Running) async {
        guard let own = try? running.members.record(for: running.engine.replica.journal) else { return }
        let digest = SyncMembershipStore.digest(own)
        for link in running.members.linkedJournals {
            guard let sharer = try? running.members.record(for: link.journal)?.resolve(),
                  running.members.links(for: link.journal).resolve(sharer).people[link.me]?.scope != nil
            else { continue }
            let sent = running.members.ownRecordSent(link.journal)
            let devices = sharer.active.map(\.device).filter { sent[$0] != digest }.sorted()
            guard !devices.isEmpty else { continue }
            do {
                try await running.transport.send(SyncControlEnvelope.membership(own).encoded, to: devices)
                try running.members.setOwnRecordSent(digest, to: devices, journal: link.journal)
            } catch {
                log.error("Own record not sent to a sharer: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Sends each of the owner's other devices each link it has not been told of.
    private func tellOwnDevicesOfLinks(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let others = Set(own.active.map(\.device)).subtracting([running.identity.device])
        guard !others.isEmpty else { return }
        for link in running.members.linkedJournals {
            let owed = others.subtracting(running.members.linkNoticesSent(link.journal))
            guard !owed.isEmpty, let record = try? running.members.record(for: link.journal) else { continue }
            do {
                let links = running.members.links(for: link.journal).union(running.members.peers(for: link.journal))
                let notice = try SignedSyncLinkNotice.sign(
                    .init(journal: own.journal, link: link, record: record, links: links), identity: running.identity,
                )
                try await running.transport.send(SyncControlEnvelope.linked(notice).encoded, to: owed.sorted())
                try running.members.linkNoticeSent(to: owed, journal: link.journal)
            } catch {
                log.error("Link not told: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Sends the pairings this device made (``SyncLinkedMirror/ownPairings(directory:identities:)``)
    /// to each of the owner's other active devices that was not sent them as they are: after a
    /// pairing or an unpairing here, and to a device that joined since. Readers' devices are
    /// never sent them.
    private func sharePairings(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let others = own.active.map(\.device).filter { $0 != running.identity.device }.sorted()
        guard !others.isEmpty else { return }
        guard let pairings = await MainActor.run(body: { SyncLinkedMirror.ownPairings() }) else { return }
        do {
            let digest = try SyncMembershipStore.pairingsDigest(pairings)
            let owed = running.members.pairingsOwed(digest, to: others)
            guard !owed.isEmpty else { return }
            try running.members.pairingsSending(to: owed)
            try await running.transport.send(SyncControlEnvelope.pairings(pairings).encoded, to: owed)
            try running.members.pairingsSent(digest, to: owed)
        } catch {
            log.error("Pairings not shared: \(String(describing: error), privacy: .public)")
        }
    }

    /// Tells the sharer's devices of each journal the owner left that have not heard it yet
    /// (``SyncLinkedLeave``).
    private func tellLeft(_ running: Running, relay: SyncRelayTransport) async {
        for (journal, left) in running.members.leftJournals where !left.owed.isEmpty {
            let recipients = left.owed.map {
                SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
            }
            var told = Set(left.owed.map(\.device))
            do {
                let leave = try SyncControlEnvelope.leave(SyncLinkedLeave(journal: journal, person: left.person)).encoded
                do {
                    try await relay.send(leave, sealedFor: recipients)
                } catch let SyncRelayError.undelivered(full) {
                    told.subtract(full)
                }
                try running.members.leftTold(journal, devices: told)
            } catch {
                log.error("Leave not told: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Ends each link whose sharer stopped sharing with the owner: what the owner wrote stays as a
    /// local profile, and the rest of the mirror goes. A device the sharer's steward removed keeps
    /// its link, dormant: it comes back when its own record holds it active again, and a device its
    /// own journal removed leaves every link as it resets.
    private func endStoppedLinks(_ running: Running) async {
        guard let stateDirectory = lastStart?.stateDirectory else { return }
        for link in running.members.linkedJournals {
            guard let sharer = try? running.members.record(for: link.journal)?.resolve(),
                  let person = running.members.links(for: link.journal).resolve(sharer).people[link.me], person.scope == nil
            else { continue }
            self.running?.linked[link.journal] = nil
            do {
                try await MainActor.run { _ = try SyncLinkedMirror.endMirror(link) }
                try running.members.removeLinked(link.journal, stateDirectory: stateDirectory)
                passes.again = true
            } catch {
                log.error("Linked journal not ended: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Paired people's mailboxes

    /// Reads each paired person's mailboxes: the one under the owner's current pairing key, and
    /// while they have not acknowledged it, the one under the key they hold
    /// (``SyncPairedPeer/earlier``), where only what refreshes a link that stands is taken
    /// (``SyncPersonLink/Message/isTakenOnRetiredKey(from:linked:follows:followed:)``). A message
    /// that opens under the current key from someone not known, proved, to hold it is their
    /// acknowledgment, however long after the rotation it comes: the pass reads the earlier
    /// mailbox one last time, then deletes it. While the acknowledgments cannot be read none is
    /// taken. Anything that opens lets announcements to them start over.
    private func readLinkMailboxes(_ running: Running, relay: SyncRelayTransport, own: SyncMembershipRecord.Resolved) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers() }
        let rotator = self.rotator(running)
        let owing = (try? rotator.owingAcknowledgment(peers)) ?? []
        for peer in peers {
            do {
                let owed = owing.contains(peer.person)
                var acknowledged = false
                var heard = false
                for identity in peer.identities {
                    let channel = peer.through(identity)
                    let current = identity.publicKey.rawRepresentation == peer.identity.publicKey.rawRepresentation
                    guard let inbox = try SyncPairingRotator.inbox(channel, relay: relay) else { continue }
                    let items = try await inbox.inbox(after: nil, wait: 0)
                    var done: [String] = []
                    for item in items {
                        guard let blob = Data(base64URLEncoded: item.blob),
                              let message = try? SyncPersonLink.open(blob, with: channel.identity, from: channel.person, key: channel.key)
                        else {
                            done.append(item.id)
                            continue
                        }
                        acknowledged = acknowledged || (current && owed)
                        guard current || takesOnRetiredKey(message, from: peer.person, running: running, own: own) else {
                            done.append(item.id)
                            continue
                        }
                        heard = true
                        if await take(message, from: channel, running: running, relay: relay, own: own) {
                            done.append(item.id)
                        }
                    }
                    if !done.isEmpty {
                        try await inbox.acknowledge(done)
                    }
                }
                if heard {
                    try running.members.restartRotation(for: peer.person, now: Self.now)
                }
                if acknowledged {
                    if try await rotator.recordAcknowledgment(of: peer, relay: relay) {
                        var rotated = !peer.earlier.isEmpty
                        if !rotated {
                            rotated = await MainActor.run {
                                ShareIdentityStore.shared.epoch(for: ProfileDirectory.shared.owner.id) > 0
                            }
                        }
                        if rotated {
                            sendCardsAgain(to: [peer.person], members: running.members)
                        }
                    }
                    passes.again = true
                }
                try await inviteIfOwed(peer, running: running, relay: relay)
            } catch {
                log.error("Paired mailbox not read: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Whether `message`, opened from `person` under a key the owner's identity was rotated out
    /// of, refreshes a link that stands here
    /// (``SyncPersonLink/Message/isTakenOnRetiredKey(from:linked:follows:followed:)``).
    private func takesOnRetiredKey(
        _ message: SyncPersonLink.Message, from person: UUID, running: Running, own: SyncMembershipRecord.Resolved,
    ) -> Bool {
        let linked: SyncLinkedJournal? = if case let .invite(invite) = message { running.members.linked(invite.journal) } else { nil }
        let follows = running.members.links(for: own.journal).resolve(own).people[person].flatMap { $0.scope == nil ? nil : $0.follows }
        let followed = follows.flatMap { try? running.members.followedRecord(anchor: $0)?.resolve() }
        return message.isTakenOnRetiredKey(from: person, linked: linked, follows: follows, followed: followed)
    }

    /// Sends `peer` the invite this device owes them: its pending one again, a day after it went
    /// out unanswered, while its share is in force; or a new one under the share in force when
    /// their steward is no active owner device (``SyncLinkedFollow/needsInvite(_:own:)``). Pending
    /// invites whose share is no longer in force are dropped first.
    private func inviteIfOwed(_ peer: SyncPairedPeer, running: Running, relay: SyncRelayTransport) async throws {
        let journal = running.engine.replica.journal
        guard let record = try running.members.record(for: journal) else { return }
        let own = try record.resolve()
        let resolved = running.members.links(for: journal).resolve(own)
        if let pending = try running.members.dropStaleInvites(resolved)[peer.person] {
            guard Self.now - pending.sentAt >= Self.inviteResendMillis else { return }
            try await sendInvite(
                id: pending.id, share: pending.share, record: record, scope: pending.scope, to: peer, relay: relay, members: running.members,
            )
        } else if let person = resolved.people[peer.person], SyncLinkedFollow.needsInvite(person, own: own),
                  let share = person.share, let scope = person.scope {
            try await sendInvite(id: UUID(), share: share, record: record, scope: scope, to: peer, relay: relay, members: running.members)
        }
    }

    /// Takes a message from a paired person's mailbox, reached under `peer.identity`: an answer
    /// goes back under the same key. Answers whether it is done with, and is acknowledged: every
    /// message but an accept that another owner device's invite awaits, and a card for a person
    /// another owner device has filed and this one has not.
    private func take(
        _ message: SyncPersonLink.Message, from peer: SyncPairedPeer, running: Running, relay: SyncRelayTransport,
        own: SyncMembershipRecord.Resolved,
    ) async -> Bool {
        switch message {
        case .holds:
            // Opening it under the current key was the acknowledgment (``readLinkMailboxes``).
            return true
        case let .invite(invite):
            let link = SyncLinkedJournal(
                journal: invite.journal, sharer: peer.person, me: peer.identity.personID, sharerName: peer.name,
                sharerKey: peer.key,
            )
            guard invite.record.journal == invite.journal else { return true }
            let installed = await installLink(link, record: invite.record, links: invite.links, running: running)
            guard installed || running.members.linked(invite.journal) != nil else { return true }
            // The device that takes the invite names the share to the owner, once. The owner's
            // other devices learn of the link from this one and show it where it is listed.
            if installed {
                SyncArrivedShares.add(link.sharer)
            }
            do {
                guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox(),
                      var record = try running.members.record(for: own.journal)
                else { return true }
                if try record.present(by: running.identity, now: Self.now) {
                    try running.members.save(record)
                }
                let accept = try SyncPersonLink.Accept(
                    invite: invite.id, journal: invite.journal, share: invite.share, record: record, identity: running.identity,
                )
                let blob = try SyncPersonLink.seal(.accept(accept), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
            } catch {
                log.error("Invite not answered: \(String(describing: error), privacy: .public)")
            }
            passes.again = true
            return true
        case let .accept(accept):
            let journal = running.engine.replica.journal
            guard accept.journal == journal, accept.record.journal != accept.journal, accept.isSigned,
                  let resolved = try? running.members.record(for: journal)?.resolve()
            else { return true }
            var links = running.members.links(for: journal)
            switch SyncLinkedFollow.handling(
                accept, from: peer.person, pending: running.members.pendingInvites[peer.person], in: links.resolve(resolved),
            ) {
            case .drop: return true
            case .leave: return false
            case .take: break
            }
            do {
                try running.members.takeFollowed(accept.record)
                try SyncLinkedFollow.accept(
                    accept.record, from: peer.person, answering: accept.share, links: &links, own: resolved,
                    followed: running.members.followedRecord(anchor: accept.record.anchor), by: running.identity, now: Self.now,
                )
                try running.members.saveLinks(links)
                try running.members.setPendingInvite(nil, for: peer.person)
            } catch {
                log.error("Linked devices not admitted: \(String(describing: error), privacy: .public)")
            }
            passes.again = true
            return true
        case let .card(card):
            return await takeCard(card, from: peer, members: running.members)
        case .hello:
            // They added the owner again: their device has no card of the owner's.
            sendCardsAgain(to: [peer.person], members: running.members)
            return true
        }
    }

    /// Sends `peer` an invite under `share` and keeps it pending, tied to that share: under each key
    /// of the owner's they may hold (``SyncPairedPeer/identities``), since they read the mailbox of
    /// one. A key whose mailbox refuses it leaves the others sent; it throws only when none took it.
    private func sendInvite(
        id: UUID, share: String, record: SyncMembershipRecord, scope: SyncShareScope, to peer: SyncPairedPeer,
        relay: SyncRelayTransport, members: SyncMembershipStore,
    ) async throws {
        guard let key = peer.publicKey else { throw LinkingError.notPaired }
        let links = members.links(for: record.journal)
        let invite = try SyncPersonLink.Invite(
            id: id, journal: record.journal, record: record, links: links.part(for: peer.person, in: links.resolve(record.resolve())),
            share: share, scope: scope,
        )
        var failure: any Error?
        var sent = false
        for identity in peer.identities {
            do {
                let channel = peer.through(identity)
                guard let mailbox = try channel.outboxMailbox() else { throw LinkingError.notPaired }
                let blob = try SyncPersonLink.seal(.invite(invite), from: channel.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
                sent = true
            } catch {
                failure = error
            }
        }
        if !sent, let failure { throw failure }
        try members.setPendingInvite(
            SyncPendingInvite(id: id, journal: record.journal, share: share, scope: scope, sentAt: Self.now), for: peer.person,
        )
    }

    // MARK: Linked outboxes and catch-ups

    /// Captures what the owner logged into each mirror and sends it to the sharer's devices and
    /// the owner's, once this device is admitted to the sharer's journal.
    func sendLinkedOutboxes(_ running: Running, token: Int) async {
        guard let stateDirectory = lastStart?.stateDirectory else { return }
        for entry in (self.running?.linked ?? [:]).values {
            guard token == generation else { return }
            let engine = entry.engine
            let me = engine.replica.device
            guard engine.membership.devices[me].map({ !$0.retired }) == true else { continue }
            let recipients = engine.membership.devices.filter { device, member in
                device != me && !member.retired && (member.person == engine.membership.owner || member.person == entry.link.me)
            }.map(\.key).sorted()
            // What the owner logs into a new mirror waits for its first catch-up with the sharer's
            // devices, which each pass asks for until one answers.
            if engine.replica.awaitingCatchUp {
                await reconcile(engine, over: running.transport)
            }
            do {
                try engine.captureLocalChanges(now: Self.now)
                await announceLinked(engine)
                try await SyncOutboxDelivery.send(
                    engine.outbox(), to: recipients, over: running.transport,
                    undelivered: SyncUndeliveredStore(file: Self.stateFile("undelivered.json", journal: entry.link.journal, in: stateDirectory)),
                    acknowledge: { try engine.acknowledge(sequence: $0) },
                    isCurrent: { token == generation },
                )
            } catch {
                log.error("Linked outbox waits: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Opens a catch-up with each of the sharer's devices for every journal this device mirrors.
    func reconcileLinked(_ running: Running, token: Int) async {
        for entry in (self.running?.linked ?? [:]).values {
            guard token == generation else { return }
            await reconcile(entry.engine, over: running.transport)
        }
    }

    /// Opens a catch-up with each of the sharer's active devices, once this device is admitted.
    private func reconcile(_ engine: SyncEngine, over transport: any SyncTransport) async {
        let me = engine.replica.device
        guard engine.membership.devices[me].map({ !$0.retired }) == true else { return }
        let peers = engine.membership.devices.filter { device, member in
            device != me && !member.retired && member.person == engine.membership.owner
        }.keys.sorted()
        for peer in peers {
            do {
                try await transport.send(engine.startReconciliation(with: peer, now: Self.now), to: [peer])
            } catch {
                log.error("Linked catch-up not started: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Who gets the owner's batches, and in which form:
    /// - Owner's own devices get every synced model whole.
    /// - Linked readers with `.everything` scope get only journal types
    ///   (``SyncMembership/linkedRecordTypes``: doses, sessions, notes).
    /// - Linked readers with `.sessions` scope get only records in sessions shared with *that*
    ///   person (plus records bound to them).
    /// Each group keeps its own partial-delivery tracker.
    nonisolated static func audiences(of engine: SyncEngine, stateDirectory: URL?) throws -> [SyncOutboxDelivery.Audience] {
        let membership = engine.membership
        let journal = engine.replica.journal
        func undelivered(_ name: String) -> SyncUndeliveredStore {
            stateDirectory.map { SyncUndeliveredStore(file: stateFile(name, journal: journal, in: $0)) } ?? SyncUndeliveredStore()
        }
        var ownerDevices: [SyncDeviceID] = []
        var linkedEverything: [SyncDeviceID] = []
        var partial: [UUID: [SyncDeviceID]] = [:]
        for device in membership.recipients(besides: engine.replica.device) {
            guard let member = membership.devices[device], !member.retired else { continue }
            if member.person == membership.owner {
                ownerDevices.append(device)
                continue
            }
            switch membership.scope(of: device) {
            case .everything: linkedEverything.append(device)
            case .sessions: partial[member.person, default: []].append(device)
            case nil: break
            }
        }
        var audiences = [SyncOutboxDelivery.Audience(recipients: ownerDevices, undelivered: undelivered("undelivered.json"))]
        if !linkedEverything.isEmpty {
            audiences.append(SyncOutboxDelivery.Audience(
                recipients: linkedEverything, undelivered: undelivered("undelivered-linked.json"),
                transform: { try engine.envelope($0, restrictedToTypes: SyncMembership.linkedRecordTypes) },
            ))
        }
        for (person, devices) in partial.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let keys = try engine.outboxKeys(for: person)
            audiences.append(SyncOutboxDelivery.Audience(
                recipients: devices, undelivered: undelivered("undelivered-\(person.uuidString).json"),
                transform: { try engine.envelope($0, restrictedTo: keys) },
            ))
        }
        return audiences
    }

    // MARK: Sharing the owner's journal

    /// Sync running for a share, started here when it was off: sharing and following a shared
    /// journal run on the device's one sync switch, so either turns it on. The journal's record is
    /// founded when this device is its first, as the device list does. `startedSync` is `true`
    /// when this call turned the switch on.
    ///
    /// Throws ``LinkingError/awaitsMerge`` when the account already has a journal and this device
    /// holds entries (the person answers ``accountMerge`` first), and ``LinkingError/notRunning``
    /// when sync cannot start here.
    @discardableResult
    func runForSharing(deviceName: String) async throws -> (context: JoinContext, startedSync: Bool) {
        let wasOn = Self.isEnabled
        var context = joinContext
        if context == nil {
            context = await turnOn()
        }
        guard let context else {
            guard accountMerge == nil else { throw LinkingError.awaitsMerge }
            // Sync could not start: the switch this call turned on goes back off, so it does
            // not start by itself later with no share made.
            if !wasOn {
                Defaults[.syncEnabled] = false
                await turnedOff()
            }
            throw LinkingError.notRunning
        }
        _ = try foundRecord(context, name: deviceName)
        return (context, !wasOn)
    }

    /// Share My Journal: shares the owner's journal with the paired `person` in `scope` and sends
    /// them the invite. Sharing with someone already shared with changes what they read. This
    /// device becomes their steward.
    func share(with person: UUID, scope: SyncShareScope) async throws {
        // Read before anything of the running sync is: a stop while this awaits is then seen.
        let peers = await MainActor.run {
            SyncLinkedMirror.mintOwnerIdentityIfPaired()
            return SyncLinkedMirror.pairedPeers()
        }
        guard let running, let relay = running.transport as? SyncRelayTransport else { throw LinkingError.notRunning }
        guard let peer = peers.first(where: { $0.person == person }) else { throw LinkingError.notPaired }
        guard let record = try running.members.record(for: running.engine.replica.journal) else { throw LinkingError.notRunning }
        var links = running.members.links(for: record.journal)
        let share = try links.share(with: person, scope: scope, by: running.identity, own: record.resolve(), now: Self.now)
        try running.members.saveLinks(links)
        try await sendInvite(id: UUID(), share: share, record: record, scope: scope, to: peer, relay: relay, members: running.members)
        await pass()
    }

    /// Stop Sharing: nothing new is sealed to `person`'s devices, which learn of it once. With
    /// sync off the stop is signed into this device's record all the same, and the next pass
    /// that runs delivers it.
    func stopSharing(with person: UUID) async throws {
        guard let state = try sharingState() else { throw LinkingError.notRunning }
        guard let identity = try running?.identity ?? SyncIdentity.saved() else { throw LinkingError.notRunning }
        do {
            try state.members.stopSharing(with: person, journal: state.journal, by: identity, now: Self.now)
        } catch SyncLinksRecord.SignError.notShared {
            // No share is in force, on another owner device's stop: an invite still waiting
            // here is all there is to end.
            try state.members.setPendingInvite(nil, for: person)
        }
        await pass()
    }

    /// Leave: the owner stops following each journal `sharer` shares with them. Its mirror ends as
    /// when the sharer stops (``SyncLinkedMirror/endMirror(_:directory:)``), the link and its
    /// records go, and the sharer's devices are told (``SyncLinkedLeave``), which stop sharing
    /// with the owner and so stop sending. An invite or notice under the share left installs
    /// nothing again. With sync off the leave is recorded on this device and the sharer's
    /// devices are told by the next pass that runs.
    func leave(_ sharer: UUID) async throws {
        guard let state = try sharingState() else { throw LinkingError.notRunning }
        for link in state.members.linkedJournals where link.sharer == sharer {
            running?.linked[link.journal] = nil
            try await MainActor.run { _ = try SyncLinkedMirror.endMirror(link) }
            try state.members.leave(link, stateDirectory: state.stateDirectory)
        }
        await pass()
    }

    /// Delete Everything on the journal's only device: stops every share of the owner's journal,
    /// drops the invites still waiting, and leaves every journal shared with the owner, each with
    /// the pass that tells the other person's devices while this device still has its mailbox.
    /// With other devices on the journal nothing ends: they go on sharing and following it. A
    /// stop or a leave that fails is logged, and the delete goes on.
    func endSharingForDeleteEverything() async {
        guard let status = try? linkedStatus(), status.ownerDevices <= 1 else { return }
        for person in Set(status.sharedWith).union(status.pending.keys) {
            do {
                try await stopSharing(with: person)
            } catch {
                log.error("Share not stopped before Delete Everything: \(String(describing: error), privacy: .public)")
            }
        }
        for sharer in status.sharers {
            do {
                try await leave(sharer)
            } catch {
                log.error("Journal not left before Delete Everything: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Who the owner's journal is shared with, the invites waiting, and the journals shared with
    /// the owner, as this device's records hold them, with sync on or off and whichever profile
    /// of the real journal is open. `nil` when this device holds no journal's record: it never
    /// synced, so it shares with no one. Throws ``LinkingError/notRunning`` when the records
    /// cannot be read now.
    func linkedStatus() throws -> SyncLinkedStatus? {
        guard let state = try sharingState() else { return nil }
        guard let record = try state.members.record(for: state.journal) else { return nil }
        guard let resolved = try? record.resolve() else { throw LinkingError.notRunning }
        return SyncLinkedStatus(
            shares: state.members.links(for: resolved.journal).resolve(resolved).shares, pending: state.members.pendingInvites,
            linked: state.members.linkedJournals, ownerDevices: resolved.active.count,
        )
    }

    /// Whether this device's saved records share the owner's journal with `person`, hold an
    /// invite for them, or follow a journal of theirs: what unpairing them must end first. Read
    /// whichever profile is open, since the records are the device's. Throws
    /// ``LinkingError/notRunning`` when the records are there and cannot be read.
    func sharesOrFollows(_ person: UUID) throws -> Bool {
        guard Self.isConfigured else { return false }
        guard let lastStart else { throw LinkingError.notRunning }
        let members = running?.members ?? SyncMembershipStore(stateDirectory: lastStart.stateDirectory)
        if members.linkedJournals.contains(where: { $0.sharer == person }) || members.pendingInvites[person] != nil {
            return true
        }
        guard let journal = running?.engine.replica.journal ?? Self.namedJournal(in: members),
              let record = try members.record(for: journal)
        else { return false }
        guard let resolved = try? record.resolve() else { throw LinkingError.notRunning }
        return members.links(for: journal).resolve(resolved).shares[person]?.scope != nil
    }

    /// The records sharing reads and writes, and the journal they are under.
    private struct SharingState {
        let members: SyncMembershipStore
        let journal: UUID
        let stateDirectory: URL
    }

    /// The running sync's records and journal, or with sync off the same as this device saved
    /// them; `nil` on a device that has named no journal. Read whichever profile of the real
    /// journal is open (``StartRequest/keepsRecords``): a stop and a leave write only these
    /// records, and the next pass that runs delivers them. Throws ``LinkingError/notRunning``
    /// when the records cannot be reached now (the decoy, a sealed store), or Delete Everything is
    /// about to remove what is saved. A replacement waiting for the next start keeps these
    /// records (``applyPendingReplacement(stateDirectory:)``), so they are read and written
    /// through it.
    private func sharingState() throws -> SharingState? {
        guard let lastStart, lastStart.keepsRecords, Self.pendingReplacement != .deleteEverything else {
            throw LinkingError.notRunning
        }
        if let running {
            return SharingState(
                members: running.members, journal: running.engine.replica.journal, stateDirectory: lastStart.stateDirectory,
            )
        }
        let members = SyncMembershipStore(stateDirectory: lastStart.stateDirectory)
        guard let journal = Self.namedJournal(in: members) else { return nil }
        return SharingState(members: members, journal: journal, stateDirectory: lastStart.stateDirectory)
    }
}

/// The journal an engine envelope names, read without checking its signature: what routes it to
/// the owner's engine or a linked one, which then checks it.
nonisolated enum SyncEnvelopeJournal {
    static func journal(of envelope: Data) -> UUID? {
        guard let decoded = try? JSONDecoder().decode(SyncEnvelope.self, from: envelope) else { return nil }
        switch decoded {
        case let .batch(signed):
            return try? SyncBatch.decodePayload(signed.payload).journal
        case let .reconcile(signed):
            switch try? JSONDecoder().decode(SyncReconcile.Message.self, from: signed.payload) {
            case let .summary(summary): return summary.journal
            case let .prints(prints): return prints.journal
            case let .state(state): return state.journal
            case nil: return nil
            }
        }
    }
}
