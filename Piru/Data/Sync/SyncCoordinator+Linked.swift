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
///   profile store for the mirror, answers with the owner's devices, and tells the owner's other
///   devices (``SignedSyncLinkNotice``). The sharer admits each answered device under the person.
/// - A reader device keeps its own person's device list in the sharer's record current, as rule 7
///   allows, and seals what it logs into the mirror to the sharer's devices and its own.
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

    /// Takes a control envelope about a journal shared with the owner: its record, or another
    /// owner device's word of a new link. Answers whether anything changed.
    func takeLinked(_ control: SyncControlEnvelope?, running: Running) async -> Bool {
        switch control {
        case let .membership(record) where record.journal != running.engine.replica.journal:
            guard running.members.linked(record.journal) != nil else { return false }
            do {
                return try running.members.merge(record, identity: running.identity)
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

    /// Linking's share of a pass: keeps this device's people in each shared journal's record,
    /// tells the owner's other devices of links, ends what was stopped, sends each linked record
    /// on, and reads the paired people's mailboxes once a minute.
    func linkedPass(_ running: Running) async {
        guard let relay = running.transport as? SyncRelayTransport,
              let own = try? running.members.record(for: running.engine.replica.journal)?.resolve(),
              own.members[running.identity.device]?.person == own.owner, own.isActive(running.identity.device)
        else { return }
        keepLinkedRecordsCurrent(running, own: own)
        await tellOwnDevicesOfLinks(running, own: own)
        // Shared before a link ends, so a removal that ends it reaches the sharer's devices.
        for link in running.members.linkedJournals {
            do {
                try await SyncMembershipGossip.share(
                    journal: link.journal, members: running.members, identity: running.identity, transport: running.transport,
                )
            } catch {
                log.error("Linked record not shared: \(String(describing: error), privacy: .public)")
            }
        }
        await endStoppedLinks(running, own: own)
        guard Self.now - linkPolledAt >= Self.linkPollMillis else { return }
        linkPolledAt = Self.now
        await readLinkMailboxes(running, relay: relay, own: own)
    }

    /// Admits each of the owner's devices missing from a shared journal's record under the owner's
    /// person there, and removes each the owner's own record removed. Each removal cites a past
    /// without the removed device's statements (rule 7.8), and is signed even when that device
    /// removed this one there: the two then stand on a ring, and its removals of the owner's other
    /// devices fall.
    private func keepLinkedRecordsCurrent(_ running: Running, own: SyncMembershipRecord.Resolved) {
        let me = running.identity.device
        for link in running.members.linkedJournals {
            guard var record = try? running.members.record(for: link.journal), let resolved = try? record.resolve(),
                  resolved.members[me]?.person == link.me, resolved.shares[link.me]?.scope != nil
            else { continue }
            var count = resolved.members.values.count { $0.person == link.me }
            var changed = false
            for device in own.ownerDevices where resolved.isActive(me) && resolved.members[device.device] == nil
                && count < SyncMembershipRecord.maxLinkedDevices {
                do {
                    try record.admit(
                        device.device, person: link.me, signingKey: device.signingKey, agreementKey: device.agreementKey,
                        name: device.name, platform: device.platform, by: running.identity, now: Self.now,
                    )
                    count += 1
                    changed = true
                } catch {
                    log.error("Own device not admitted to a linked journal: \(String(describing: error), privacy: .public)")
                }
            }
            let firstSeen = running.members.ownDevicesFirstSeen(link.journal)
            let seen = Self.firstSeen(in: resolved, person: link.me, own: own, known: firstSeen, now: Self.now)
            if seen != firstSeen {
                try? running.members.setOwnDevicesFirstSeen(seen, journal: link.journal)
            }
            let unvouched = Self.outdatedOwnDevices(
                in: resolved, person: link.me, own: own, firstSeen: seen, now: Self.now, includingRemoved: true,
            )
            for device in unvouched where resolved.isActive(device) {
                if (try? record.remove(device, by: running.identity, now: Self.now, revoking: Set(unvouched))) != nil {
                    changed = true
                }
            }
            if changed {
                try? running.members.save(record)
            }
        }
    }

    /// How long a device of the owner's person may sit in a linked record while the owner's own
    /// record has never heard of it: another owner device admits one that just joined as soon as
    /// it merges the join, which this device may merge a few passes later.
    nonisolated static let unknownOwnDeviceGraceMillis: Int64 = 24 * 3600 * 1000

    /// The active devices of `person` in a linked journal's record that its own journal does not
    /// vouch for, and the removed ones too when `includingRemoved`: each one `own` holds as removed
    /// or under another person than its owner, and each one `own` has never seen that this device
    /// first found more than ``unknownOwnDeviceGraceMillis`` ago (`firstSeen`, this device's
    /// clock). A device must be removed for the sharer to stop sealing to it, since the linked
    /// record admits it on its own; a revoking removal leaves out what the removed ones signed.
    nonisolated static func outdatedOwnDevices(
        in linked: SyncMembershipRecord.Resolved, person: UUID, own: SyncMembershipRecord.Resolved,
        firstSeen: [SyncDeviceID: Int64], now: Int64, includingRemoved: Bool = false,
    ) -> [SyncDeviceID] {
        linked.members.values.filter { member in
            guard member.person == person, includingRemoved || !member.removed else { return false }
            if let mine = own.members[member.device] { return mine.removed || mine.person != own.owner }
            return firstSeen[member.device].map { now - $0 > unknownOwnDeviceGraceMillis } ?? false
        }.map(\.device).sorted()
    }

    /// Whether every standing removal of `me` in a linked record was signed by a device of `me`'s
    /// own person that `own`, the owner's own record, holds as an active owner device: a removal
    /// that may yet be answered.
    nonisolated static func removedByOwnTrustedDevice(
        _ record: SyncMembershipRecord, resolved: SyncMembershipRecord.Resolved, me: SyncDeviceID, person: UUID,
        own: SyncMembershipRecord.Resolved,
    ) -> Bool {
        let removers = resolved.standing.compactMap { id -> SyncDeviceID? in
            guard let statement = record.statements[id]?.statement, statement.kind == .remove, statement.device == me
            else { return nil }
            return statement.signer
        }
        return !removers.isEmpty && removers.allSatisfy { remover in
            resolved.members[remover]?.person == person && own.ownerDevices.contains { $0.device == remover }
        }
    }

    /// `known` with each active device of `person` in the linked record that `own` has never seen
    /// added at `now`, and every entry for a device `own` now knows or the record dropped left out.
    nonisolated static func firstSeen(
        in linked: SyncMembershipRecord.Resolved, person: UUID, own: SyncMembershipRecord.Resolved,
        known: [SyncDeviceID: Int64], now: Int64,
    ) -> [SyncDeviceID: Int64] {
        var seen: [SyncDeviceID: Int64] = [:]
        for member in linked.members.values
            where member.person == person && !member.removed && own.members[member.device] == nil {
            seen[member.device] = known[member.device] ?? now
        }
        return seen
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

    /// Ends each link whose sharer stopped sharing with the owner, or removed this device: what
    /// the owner wrote stays as a local profile, and the rest of the mirror goes. A removal signed
    /// by another of the owner's devices that the owner's own record still holds active waits:
    /// that device may be a thief, and once the owner removes it there this device answers with
    /// its removal (``keepLinkedRecordsCurrent(_:own:)``), which undoes the removals it signed.
    private func endStoppedLinks(_ running: Running, own: SyncMembershipRecord.Resolved) async {
        guard let stateDirectory = lastStart?.stateDirectory else { return }
        for link in running.members.linkedJournals {
            guard let record = try? running.members.record(for: link.journal), let resolved = try? record.resolve() else { continue }
            let stopped = resolved.shares[link.me].map { $0.scope == nil } ?? false
            let removed = resolved.members[running.identity.device]?.removed == true
            guard stopped || removed && !Self.removedByOwnTrustedDevice(
                record, resolved: resolved, me: running.identity.device, person: link.me, own: own,
            ) else { continue }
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
            let parties = own.ownerDevices.map {
                SyncPersonLink.Party(
                    device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey, name: $0.name, platform: $0.platform,
                )
            }
            do {
                guard let key = peer.publicKey, let mailbox = try peer.outboxMailbox() else { return }
                let accept = SyncPersonLink.Accept(invite: invite.id, journal: invite.journal, devices: parties)
                let blob = try SyncPersonLink.seal(.accept(accept), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
            } catch {
                log.error("Invite not answered: \(String(describing: error), privacy: .public)")
            }
            passAgain = true
        case let .accept(accept):
            guard let invite = running.members.pendingInvites[peer.person], invite.id == accept.invite,
                  accept.journal == running.engine.replica.journal,
                  var record = try? running.members.record(for: accept.journal)
            else { return }
            for party in accept.devices.prefix(SyncMembershipRecord.maxLinkedDevices) {
                do {
                    try record.admit(
                        party.device, person: peer.person, signingKey: party.signingKey, agreementKey: party.agreementKey,
                        name: party.name, platform: party.platform, by: running.identity, now: Self.now,
                    )
                } catch {
                    log.error("Linked device not admitted: \(String(describing: error), privacy: .public)")
                }
            }
            do {
                try running.members.save(record)
                try running.members.setPendingInvite(nil, for: peer.person)
            } catch {
                log.error("Linked devices not saved: \(String(describing: error), privacy: .public)")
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
