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
nonisolated struct SyncLinkedStatus: Sendable {
    /// The people the owner's journal is shared with, or was, by pairing person id.
    var shares: [UUID: SyncMembershipRecord.Share] = [:]
    /// The invites the owner sent that nobody has answered yet, by person.
    var pending: [UUID: SyncPendingInvite] = [:]
    /// The journals shared with the owner.
    var linked: [SyncLinkedJournal] = []
    /// The owner's devices, which Sharing counts.
    var ownerDevices = 0
}

/// Linked people (relay protocol, "Linked people"): sharing the owner's journal with a paired
/// person, and mirroring the journals paired people share with the owner.
///
/// - The sharer signs a `share` naming the person's pairing id and scope into their record, and
///   sends an invite through the mailbox only the two paired devices can name
///   (``SyncPersonLink``). The person's paired device installs the link, empties the sharer's
///   profile store for the mirror, answers with its own journal's record, and tells the owner's
///   other devices (``SignedSyncLinkNotice``). The sharer admits the devices that record resolves
///   under the person, following it (``SyncLinkedFollow``).
/// - A reader device sends its own journal's record to the sharer's devices whenever it changes,
///   and the sharer's devices keep the person's devices in step with it. Only the sharer's
///   devices sign the sharer's record. A reader device seals what it logs into the mirror to the
///   sharer's devices and its own.
/// - `stop` ends it: the reader keeps what it wrote as a local profile and forgets the rest.
extension SyncCoordinator {
    /// How often a pass reads the mailboxes paired people write to.
    private static let linkPollMillis: Int64 = 60000
    /// An invite unanswered this long is sent again, before the relay drops the first.
    private static let inviteResendMillis: Int64 = 20 * 3600 * 1000

    enum LinkingError: Error, Equatable {
        /// Sync is off, or runs through no relay.
        case notRunning
        /// The person is no one the owner paired with on this device.
        case notPaired
    }

    // MARK: Engines

    /// An engine for each journal shared with the owner, kept from the last pass or made, each
    /// over its sharer's store and under the membership its record says now.
    func linkedEngines(_ running: Running) async -> [UUID: LinkedRunning] {
        guard let stateDirectory = lastStart?.stateDirectory else { return [:] }
        var engines: [UUID: LinkedRunning] = [:]
        for link in running.members.linkedJournals {
            guard let resolved = try? running.members.record(for: link.journal)?.resolve() else { continue }
            if let existing = running.linked[link.journal] {
                existing.engine.membership = resolved.membership
                engines[link.journal] = existing
                continue
            }
            guard let container = await MainActor.run(body: { SyncLinkedMirror.container(for: link) }) else { continue }
            do {
                let state = try SyncStateStore(url: Self.stateFile("state.sqlite", journal: link.journal, in: stateDirectory))
                let engine = SyncEngine(
                    container: container, state: state, codec: running.identity.codec, membership: resolved.membership,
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
            SharedExperienceStore.shared.invalidate()
        }
    }

    // MARK: Control

    /// Takes a control envelope about another journal: the record of a journal shared with the
    /// owner, the own record of a person the owner's journal follows (``SyncLinkedFollow``), or
    /// another owner device's word of a new link. Answers whether anything changed.
    func takeLinked(_ control: SyncControlEnvelope?, running: Running) async -> Bool {
        switch control {
        case let .membership(record) where record.journal != running.engine.replica.journal:
            do {
                if running.members.linked(record.journal) != nil {
                    return try running.members.merge(record, identity: running.identity)
                }
                guard let own = try running.members.record(for: running.engine.replica.journal),
                      let person = own.person(following: record.anchor)
                else { return false }
                return try running.members.takeFollowed(record, person: person)
            } catch {
                log.error("Linked record not merged: \(String(describing: error), privacy: .public)")
                return false
            }
        case let .linked(signed):
            guard let own = try? running.members.record(for: running.engine.replica.journal)?.resolve(),
                  let notice = signed.open(own: own)
            else { return false }
            return await installLink(notice.link, record: notice.record, running: running)
        default:
            return false
        }
    }

    /// Installs a journal shared with the owner and readies its mirror, or merges its record when
    /// the link is here already. Answers whether anything changed.
    private func installLink(_ link: SyncLinkedJournal, record: SyncMembershipRecord, running: Running) async -> Bool {
        guard link.journal != running.engine.replica.journal, record.journal == link.journal,
              let resolved = try? record.resolve(), resolved.shares[link.me]?.scope != nil
        else { return false }
        if running.members.linked(link.journal) != nil {
            return (try? running.members.merge(record, identity: running.identity)) ?? false
        }
        do {
            guard try running.members.installLinked(link, record: record) else { return false }
            try await MainActor.run { try SyncLinkedMirror.startMirror(link) }
            return true
        } catch {
            log.error("Linked journal not installed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // MARK: The pass

    /// Linking's share of a pass: keeps the people the owner's journal is shared with in step with
    /// their own records, sends the owner's own record to the journals shared with the owner, tells
    /// the owner's other devices of links, ends what was stopped, sends each linked record on, and
    /// reads the paired people's mailboxes once a minute.
    func linkedPass(_ running: Running) async {
        guard let relay = running.transport as? SyncRelayTransport,
              let own = try? running.members.record(for: running.engine.replica.journal)?.resolve(),
              own.members[running.identity.device]?.person == own.owner, own.isActive(running.identity.device)
        else { return }
        await followLinkedPeople(running, own: own)
        await sendOwnRecordToSharers(running)
        await tellOwnDevicesOfLinks(running, own: own)
        for link in running.members.linkedJournals {
            do {
                try await SyncMembershipGossip.share(
                    journal: link.journal, members: running.members, identity: running.identity, transport: running.transport,
                )
            } catch {
                log.error("Linked record not shared: \(String(describing: error), privacy: .public)")
            }
        }
        await endStoppedLinks(running)
        guard Self.now - linkPolledAt >= Self.linkPollMillis else { return }
        linkPolledAt = Self.now
        await readLinkMailboxes(running, relay: relay, own: own)
    }

    /// Keeps each shared person's devices in the owner's record in step with their own record
    /// (``SyncLinkedFollow``), shares what that signed, and sends each followed record this device
    /// took something new into on to the owner's other devices, so each follows from the same.
    private func followLinkedPeople(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let journal = running.engine.replica.journal
        guard var record = try? running.members.record(for: journal) else { return }
        let followed = running.members.followedRecords
        var changed = false
        for person in own.shares.filter({ $0.value.scope != nil }).keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let theirs = followed.filter { $0.person == person }.map(\.record)
            changed = SyncLinkedFollow.follow(person, in: &record, own: theirs, by: running.identity, now: Self.now) || changed
        }
        if changed {
            do {
                try running.members.save(record)
                try await SyncMembershipGossip.share(
                    journal: journal, members: running.members, identity: running.identity, transport: running.transport,
                )
            } catch {
                log.error("Linked devices not followed: \(String(describing: error), privacy: .public)")
            }
            passAgain = true
        }
        let others = own.ownerDevices.map(\.device).filter { $0 != running.identity.device }.sorted()
        let anchors = record.followedAnchors
        for (_, followedRecord) in followed
            where anchors.contains(followedRecord.anchor) && running.members.followedNeedsSharing(followedRecord) {
            do {
                if !others.isEmpty {
                    try await running.transport.send(SyncControlEnvelope.membership(followedRecord).encoded, to: others)
                }
                try running.members.followedShared(followedRecord)
            } catch {
                log.error("Followed record not shared: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Sends the owner's own record to the sharer's devices of each journal shared with the owner
    /// whenever it changed since: what those devices follow to keep the owner's devices in that
    /// journal. Sent from a device the sharer's record removed too, whose record the sharer's
    /// devices still take, so the answer of a device a thief removed there arrives.
    private func sendOwnRecordToSharers(_ running: Running) async {
        guard let own = try? running.members.record(for: running.engine.replica.journal) else { return }
        let digest = SyncMembershipStore.digest(own)
        for link in running.members.linkedJournals where running.members.ownRecordSent(link.journal) != digest {
            guard let sharer = try? running.members.record(for: link.journal)?.resolve(),
                  sharer.shares[link.me]?.scope != nil
            else { continue }
            let devices = sharer.ownerDevices.map(\.device).sorted()
            guard !devices.isEmpty else { continue }
            do {
                try await running.transport.send(SyncControlEnvelope.membership(own).encoded, to: devices)
                try running.members.setOwnRecordSent(digest, journal: link.journal)
            } catch {
                log.error("Own record not sent to a sharer: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Sends each of the owner's other devices each link it has not been told of.
    private func tellOwnDevicesOfLinks(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        let others = Set(own.ownerDevices.map(\.device)).subtracting([running.identity.device])
        guard !others.isEmpty else { return }
        for link in running.members.linkedJournals {
            let owed = others.subtracting(running.members.linkNoticesSent(link.journal))
            guard !owed.isEmpty, let record = try? running.members.record(for: link.journal) else { continue }
            do {
                let notice = try SignedSyncLinkNotice.sign(
                    .init(journal: own.journal, link: link, record: record), identity: running.identity,
                )
                try await running.transport.send(SyncControlEnvelope.linked(notice).encoded, to: owed.sorted())
                try running.members.linkNoticeSent(to: owed, journal: link.journal)
            } catch {
                log.error("Link not told: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Ends each link whose sharer stopped sharing with the owner: what the owner wrote stays as a
    /// local profile, and the rest of the mirror goes. A device the sharer's record removed keeps
    /// its link, dormant: it comes back when its own record holds it active again, and a device its
    /// own journal removed leaves every link as it resets.
    private func endStoppedLinks(_ running: Running) async {
        guard let stateDirectory = lastStart?.stateDirectory else { return }
        for link in running.members.linkedJournals {
            guard let record = try? running.members.record(for: link.journal), let resolved = try? record.resolve(),
                  resolved.shares[link.me].map({ $0.scope == nil }) ?? false
            else { continue }
            self.running?.linked[link.journal] = nil
            do {
                try await MainActor.run { _ = try SyncLinkedMirror.endMirror(link) }
                try running.members.removeLinked(link.journal, stateDirectory: stateDirectory)
                passAgain = true
            } catch {
                log.error("Linked journal not ended: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Paired people's mailboxes

    private func readLinkMailboxes(_ running: Running, relay: SyncRelayTransport, own: SyncMembershipRecord.Resolved) async {
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers() }
        for peer in peers {
            do {
                guard let key = try peer.inboxKey() else { continue }
                let inbox = SyncRelayTransport(
                    base: relay.base,
                    identity: SyncIdentity(device: running.identity.device, signingKey: key, agreementKey: running.identity.agreementKey),
                    membership: SyncMembership(owner: own.owner),
                )
                let items = try await inbox.inbox(after: nil, wait: 0)
                for item in items {
                    guard let blob = Data(base64URLEncoded: item.blob),
                          let message = try? SyncPersonLink.open(blob, with: peer.identity, from: peer.person, key: peer.key)
                    else { continue }
                    await take(message, from: peer, running: running, relay: relay, own: own)
                }
                try await inbox.acknowledge(items.map(\.id))
                if let invite = running.members.pendingInvites[peer.person], Self.now - invite.sentAt >= Self.inviteResendMillis,
                   let record = try running.members.record(for: invite.journal) {
                    try await sendInvite(id: invite.id, record: record, scope: invite.scope, to: peer, relay: relay, members: running.members)
                }
            } catch {
                log.error("Paired mailbox not read: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func take(
        _ message: SyncPersonLink.Message, from peer: SyncPairedPeer, running: Running, relay: SyncRelayTransport,
        own: SyncMembershipRecord.Resolved,
    ) async {
        switch message {
        case let .invite(invite):
            let link = SyncLinkedJournal(
                journal: invite.journal, sharer: peer.person, me: peer.identity.personID, sharerName: peer.name,
                sharerKey: peer.key,
            )
            guard invite.record.journal == invite.journal else { return }
            if running.members.linked(invite.journal) == nil {
                guard await installLink(link, record: invite.record, running: running) else { return }
            }
            _ = try? running.members.merge(invite.record, identity: running.identity)
            do {
                guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox(),
                      let record = try running.members.record(for: own.journal)
                else { return }
                let accept = SyncPersonLink.Accept(invite: invite.id, journal: invite.journal, record: record)
                let blob = try SyncPersonLink.seal(.accept(accept), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
            } catch {
                log.error("Invite not answered: \(String(describing: error), privacy: .public)")
            }
            passAgain = true
        case let .accept(accept):
            guard let invite = running.members.pendingInvites[peer.person], invite.id == accept.invite,
                  accept.journal == running.engine.replica.journal, accept.record.journal != accept.journal,
                  (try? accept.record.resolve()) != nil, var record = try? running.members.record(for: accept.journal)
            else { return }
            do {
                // The accept came through the pairing mailbox, so its record is the person's own
                // journal's: the anchor every admission of theirs follows from now on.
                guard try running.members.takeFollowed(accept.record, person: peer.person)
                    || running.members.followedRecords(of: peer.person).contains(where: { $0.anchor == accept.record.anchor })
                else { return }
                SyncLinkedFollow.follow(
                    peer.person, in: &record, own: running.members.followedRecords(of: peer.person), pins: [accept.record.anchor],
                    by: running.identity, now: Self.now,
                )
                try running.members.save(record)
                try running.members.setPendingInvite(nil, for: peer.person)
            } catch {
                log.error("Linked devices not admitted: \(String(describing: error), privacy: .public)")
            }
            passAgain = true
        }
    }

    private func sendInvite(
        id: UUID, record: SyncMembershipRecord, scope: SyncShareScope, to peer: SyncPairedPeer, relay: SyncRelayTransport,
        members: SyncMembershipStore,
    ) async throws {
        guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox() else { throw LinkingError.notPaired }
        let invite = SyncPersonLink.Invite(id: id, journal: record.journal, record: record, scope: scope)
        let blob = try SyncPersonLink.seal(.invite(invite), from: peer.identity, to: peer.person, key: key)
        try await relay.send(blob: blob, toMailboxes: [mailbox])
        try members.setPendingInvite(SyncPendingInvite(id: id, journal: record.journal, scope: scope, sentAt: Self.now), for: peer.person)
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

    /// Who gets the owner's batches, and in which form: whole for the owner's devices and the
    /// people who read everything, and for each person who reads sessions alone, the batch
    /// narrowed to what they read (``SyncEngine/envelope(_:restrictedTo:)``), each with its own
    /// account of partial sends.
    nonisolated static func audiences(of engine: SyncEngine, stateDirectory: URL?) throws -> [SyncOutboxDelivery.Audience] {
        let membership = engine.membership
        let journal = engine.replica.journal
        func undelivered(_ name: String) -> SyncUndeliveredStore {
            stateDirectory.map { SyncUndeliveredStore(file: stateFile(name, journal: journal, in: $0)) } ?? SyncUndeliveredStore()
        }
        var whole: [SyncDeviceID] = []
        var partial: [UUID: [SyncDeviceID]] = [:]
        for device in membership.recipients(besides: engine.replica.device) {
            switch membership.scope(of: device) {
            case .everything: whole.append(device)
            case .sessions: membership.devices[device].map { partial[$0.person, default: []].append(device) }
            case nil: break
            }
        }
        var audiences = [SyncOutboxDelivery.Audience(recipients: whole, undelivered: undelivered("undelivered.json"))]
        for (person, devices) in partial.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let first = devices.first, let keys = try engine.readable(by: first) else { continue }
            audiences.append(SyncOutboxDelivery.Audience(
                recipients: devices, undelivered: undelivered("undelivered-\(person.uuidString).json"),
                transform: { try engine.envelope($0, restrictedTo: keys) },
            ))
        }
        return audiences
    }

    // MARK: Sharing the owner's journal

    /// Share My Journal: shares the owner's journal with the paired `person` in `scope` and sends
    /// them the invite. Sharing with someone already shared with changes what they read.
    func share(with person: UUID, scope: SyncShareScope) async throws {
        guard let running, let relay = running.transport as? SyncRelayTransport else { throw LinkingError.notRunning }
        let peers = await MainActor.run { SyncLinkedMirror.pairedPeers() }
        guard let peer = peers.first(where: { $0.person == person }) else { throw LinkingError.notPaired }
        guard var record = try running.members.record(for: running.engine.replica.journal) else { throw LinkingError.notRunning }
        try record.share(with: person, scope: scope, by: running.identity, now: Self.now)
        try running.members.save(record)
        try await sendInvite(id: UUID(), record: record, scope: scope, to: peer, relay: relay, members: running.members)
        await pass()
    }

    /// Stop Sharing: nothing new is sealed to `person`'s devices, which learn of it once.
    func stopSharing(with person: UUID) async throws {
        guard let running, var record = try running.members.record(for: running.engine.replica.journal) else {
            throw LinkingError.notRunning
        }
        try record.stopSharing(with: person, by: running.identity, now: Self.now)
        try running.members.save(record)
        try running.members.setPendingInvite(nil, for: person)
        await pass()
    }

    /// Who the owner's journal is shared with, the invites waiting, and the journals shared with
    /// the owner; `nil` while sync is off.
    func linkedStatus() -> SyncLinkedStatus? {
        guard let running, let resolved = try? running.members.record(for: running.engine.replica.journal)?.resolve() else {
            return nil
        }
        return SyncLinkedStatus(
            shares: resolved.shares, pending: running.members.pendingInvites, linked: running.members.linkedJournals,
            ownerDevices: resolved.ownerDevices.count,
        )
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
