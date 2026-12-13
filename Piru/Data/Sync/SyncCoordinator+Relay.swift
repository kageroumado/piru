import CryptoKit
import Foundation
import os

/// How the coordinator links through the Piru relay.
///
/// - No `-piruSyncFolder`: the relay carries sync and the membership is this device alone, under a
///   journal and owner id kept in `UserDefaults`, until joining adds the others.
/// - `-piruSyncFolder <dir> -piruRelayURL <url>` (DEBUG): the folder still says who the members
///   are, and the relay carries the envelopes, so two simulators can sync through a local relay.
/// - `-piruSyncFolder <dir>` alone: the folder carries both.
extension SyncCoordinator {
    /// Whether a build without a DEBUG launch argument syncs through the relay. Turning this on
    /// ships sync: the switch appears in onboarding and Your Devices.
    nonisolated static let relayShips = true

    /// The relay a debug launch names with `-piruRelayURL`, which outranks the person's choice.
    nonisolated static var relayOverride: URL? {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-piruRelayURL"), arguments.indices.contains(index + 1),
               let url = URL(string: arguments[index + 1]), url.scheme == "https" || url.scheme == "http" {
                return url
            }
        #endif
        return nil
    }

    /// The relay this device talks to (``SyncServerChoice``), or `nil` while it links through
    /// none: this build ships no sync, or the address of the person's own server is lost.
    nonisolated static var relayURL: URL? {
        if let relayOverride { return relayOverride }
        return relayShips ? SyncServerChoice.inUse?.url : nil
    }

    private nonisolated static let relayJournalKey = "sync.relay.journal"
    private nonisolated static let relayOwnerKey = "sync.relay.owner"

    /// The journal and owner this device syncs through the relay, made on first use.
    nonisolated static func relayJournal() -> (journal: UUID, owner: UUID) {
        func stored(_ key: String) -> UUID {
            if let text = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: text) { return id }
            let id = UUID()
            UserDefaults.standard.set(id.uuidString, forKey: key)
            return id
        }
        return (stored(relayJournalKey), stored(relayOwnerKey))
    }

    /// The journal this device syncs through the relay, or `nil` before it named one. Makes nothing.
    nonisolated static func namedRelayJournal() -> UUID? {
        UserDefaults.standard.string(forKey: relayJournalKey).flatMap(UUID.init(uuidString:))
    }

    /// The relay link with this device as the only member.
    nonisolated static func relayLink(identity: SyncIdentity, base: URL) -> SyncLink {
        let (journal, owner) = relayJournal()
        var membership = SyncMembership(owner: owner)
        membership.devices[identity.device] = identity.member(person: owner)
        return SyncLink(
            journal: journal, membership: membership,
            transport: SyncRelayTransport(base: base, identity: identity, membership: membership),
        )
    }

    /// `transport`, sealing to and opening from `membership` when it is the relay's, and also
    /// opening what `couriers` seal: the admission keys' couriers, which no batch is ever sent to.
    /// `held` is the set of items it cannot open yet, kept in the sync state.
    nonisolated static func transport(
        _ transport: any SyncTransport, membership: SyncMembership,
        couriers: [SyncDeviceID: SyncMembership.Device] = [:], held: SyncRelayHeldItems? = nil, own: SyncMembership? = nil,
    ) -> any SyncTransport {
        guard var relay = transport as? SyncRelayTransport else { return transport }
        var accepted = membership
        for (device, courier) in couriers where accepted.devices[device] == nil {
            accepted.devices[device] = courier
        }
        relay.membership = accepted
        if let own {
            // Only retired devices of people *currently* shared with may still forward their
            // person's own membership record (e.g. during recovery from a thief's removal).
            relay.lateRecordSenders = Set(own.devices.filter {
                $0.value.retired && $0.value.person != own.owner && own.readers[$0.value.person] != nil
            }.keys)
        }
        if let held {
            relay.held = held
        }
        return relay
    }

    /// The file in `journal`'s sync state that `name` is kept in: never in `UserDefaults`, which
    /// device and iCloud backups hold, since these files name peers' mailboxes.
    nonisolated static func stateFile(_ name: String, journal: UUID, in stateDirectory: URL) -> URL {
        stateDirectory.appending(path: journal.uuidString).appending(path: name)
    }

    nonisolated static func heldItems(journal: UUID, in stateDirectory: URL) -> SyncRelayHeldItems {
        SyncRelayHeldItems.stored(in: stateFile("relay-held.json", journal: journal, in: stateDirectory))
    }

    /// `link` with its envelopes carried by the relay at `base` instead.
    nonisolated static func overRelay(_ link: SyncLink, identity: SyncIdentity, base: URL) -> SyncLink {
        SyncLink(
            journal: link.journal, membership: link.membership,
            transport: SyncRelayTransport(base: base, identity: identity, membership: link.membership),
        )
    }

    /// Sync was turned off on this device: stop, then delete its mailbox on the relay, with what
    /// waits there and its push token. A failure leaves the mailbox to the relay's 90-day expiry.
    func turnedOff() async {
        let relay = running?.transport as? SyncRelayTransport ?? Self.idleRelay()
        stop()
        accountMerge = nil
        approvedAccountMerge = nil
        mergeCopy = nil
        SyncActivity.clear()
        // Deleting the mailbox deletes its push token too.
        SyncPushRegistration.shared.forget()
        clearSameAccountWait()
        guard let relay else { return }
        do {
            try await relay.deleteMailbox()
        } catch {
            log.error("Mailbox not deleted: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Changing the server

    /// Why the server cannot change yet.
    nonisolated enum ServerChangeBlock: Equatable, Sendable {
        /// Send & Receive Journal is on.
        case syncOn
        /// The owner shares with these people.
        case people([String])
    }

    /// What stands in the way of a server change, or `nil` from a clean state: sync off on this
    /// device and nobody shared with. A change moves no journal and no pairing, so there must
    /// be none to move. People are counted from the profiles on this device as well as from
    /// the pairings it can read, so a pairing whose key does not read still counts. Nothing
    /// stands in the way while the address is lost: naming it again changes no server.
    func serverChangeBlock() async -> ServerChangeBlock? {
        guard SyncServerChoice.inUse != nil else { return nil }
        if Self.isEnabled { return .syncOn }
        let people = await MainActor.run {
            var names = ProfileDirectory.shared.people.map(\.profile.name)
            names += SyncLinkedMirror.pairedPeers().map(\.name).filter { !names.contains($0) }
            return names
        }
        return people.isEmpty ? nil : .people(people)
    }

    nonisolated enum ServerChangeError: Error {
        case blocked(ServerChangeBlock)
        /// No launch has named the journal's store yet, or another reset is running.
        case notReady
    }

    /// Moves this device to `choice` from a clean state (``serverChangeBlock()``). It runs the
    /// Remove This Device reset, so no membership, sync state, invite or mailbox of the old
    /// server stays, and takes a new device identity, so the two servers' operators hold no key
    /// in common for this device. The journal's entries stay. The device then founds a journal
    /// alone on the new server the next time sync is turned on.
    ///
    /// With the address lost (``SyncServerChoice/Kept/lost``) there is no server to leave:
    /// `choice` is saved and sync picks up where the switch stands.
    func changeServer(to choice: SyncServerChoice) async throws {
        guard let old = SyncServerChoice.inUse else {
            SyncServerChoice.save(choice)
            await resume()
            return
        }
        if let block = await serverChangeBlock() { throw ServerChangeError.blocked(block) }
        guard old != choice else { return SyncServerChoice.save(choice) }
        guard try await resetSync(leavingAccount: true, restarting: false) else { throw ServerChangeError.notReady }
        _ = try SyncIdentity.load(renew: true)
        SyncRelayClockOffset.forget(old.host)
        Self.clearRelayDefaults()
        SyncPushRegistration.shared.forget()
        SyncServerChoice.save(choice)
        // Someone who said hello on the old server is reached through it and no other.
        await MainActor.run { SyncIntroductionsModel.shared.load() }
    }

    /// Clears the relay journal and owner ids this device keeps in its defaults: the next
    /// journal it founds takes new ones.
    nonisolated static func clearRelayDefaults() {
        UserDefaults.standard.removeObject(forKey: relayJournalKey)
        UserDefaults.standard.removeObject(forKey: relayOwnerKey)
    }

    /// A transport for this device's saved identity while sync is not running, or `nil` when no
    /// relay is in use or the device never made an identity.
    nonisolated static func idleRelay() -> SyncRelayTransport? {
        guard let base = relayURL, let identity = try? SyncIdentity.saved() else { return nil }
        return SyncRelayTransport(base: base, identity: identity, membership: SyncMembership(owner: UUID()))
    }

    // MARK: Listening

    /// Keeps one long-poll inbox read open on the relay and runs a pass whenever something new
    /// arrives, so changes land within seconds while the app is in the foreground, and the same
    /// on each mailbox a paired person writes to (``listenToPeopleUntilStopped()``). ``start`` and
    /// ``resume`` open them; going to the background and ``stop()`` close them.
    func listen() {
        guard running?.transport is SyncRelayTransport else { return }
        if listener == nil {
            listener = Task(name: "Sync relay listener") { await self.listenUntilStopped() }
        }
        if peopleListener == nil {
            peopleListener = Task(name: "Sync people listener") { await self.listenToPeopleUntilStopped() }
        }
    }

    func stopListening() {
        listener?.cancel()
        listener = nil
        peopleListener?.cancel()
        peopleListener = nil
    }

    /// The listener's loop. It waits for items newer than the newest it has seen, so an item a
    /// pass leaves behind (held, or failing) is retried by the regular pass, never in a spin. A
    /// failed read waits ``SyncRelayTransport/listenerBackoff(failures:after:)`` before the next,
    /// and a read that found something waits a second, so a relay that always answers "new"
    /// costs a pass a second and no more.
    private func listenUntilStopped() async {
        var newest: String?
        var failures = 0
        while !Task.isCancelled, var relay = running?.transport as? SyncRelayTransport {
            relay.wait = 25
            do {
                if let seen = try await relay.waitForItems(after: newest) {
                    newest = seen
                    await pass()
                    try? await Task.sleep(for: .seconds(1))
                }
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                try? await Task.sleep(for: SyncRelayTransport.listenerBackoff(failures: failures, after: error))
            }
        }
    }

    // MARK: Listening to paired people

    /// The most paired people's mailboxes listened to at once, the first by person id: with the
    /// device's own and the hello mailbox it keeps a device well under the relay's long-polls per
    /// address. The rest are read once a minute by the pass.
    private static let maxPeopleListened = 8
    /// How often the set of mailboxes listened to is brought in line with who is paired.
    private static let peopleListenerRefresh: Duration = .seconds(30)

    /// Keeps a long-poll open on the mailbox each paired person writes to and on the owner's
    /// hello mailbox, so a card, a share, its answer or a hello lands within seconds while the
    /// app is in the foreground. The pass reads those mailboxes once a minute at most, and only
    /// when something else starts one.
    private func listenToPeopleUntilStopped() async {
        var polls: [String: Task<Void, Never>] = [:]
        while !Task.isCancelled, let relay = running?.transport as? SyncRelayTransport {
            let (inboxes, hello) = await peopleInboxes(base: relay.base)
            for (mailbox, poll) in polls where inboxes[mailbox] == nil {
                poll.cancel()
                polls[mailbox] = nil
            }
            for (mailbox, inbox) in inboxes where polls[mailbox] == nil {
                polls[mailbox] = mailbox == hello
                    ? Task(name: "Sync hello listener") { await self.listen(toHellos: inbox) }
                    : Task(name: "Sync person listener") { await self.listen(toPerson: inbox) }
            }
            try? await Task.sleep(for: Self.peopleListenerRefresh)
        }
        for poll in polls.values {
            poll.cancel()
        }
    }

    /// The mailboxes to listen to, by mailbox id, each with a transport that reads it, and which
    /// of them is the owner's hello mailbox.
    private func peopleInboxes(base: URL) async -> (inboxes: [String: SyncRelayTransport], hello: String?) {
        let (peers, owner) = await MainActor.run { (SyncLinkedMirror.pairedPeers(), SyncHelloIntake.ownerIdentity()) }
        var inboxes: [String: SyncRelayTransport] = [:]
        for peer in peers.sorted(by: { $0.person.uuidString < $1.person.uuidString }).prefix(Self.maxPeopleListened) {
            guard let key = try? peer.inboxKey() else { continue }
            inboxes[RelayRequestSigner.mailbox(of: key.publicKey.rawRepresentation)] = SyncRelayTransport(
                base: base,
                identity: SyncIdentity(signingKey: key, agreementKey: peer.identity.privateKey),
                membership: SyncMembership(owner: peer.identity.personID),
            )
        }
        // The hello mailbox costs the relay a waiting request like any other: it is held open only
        // while an invite shown lately may still be taken.
        if SyncHelloStore.shared.awaitsHellos(), let owner, let mailbox = try? SyncPersonLink.helloMailbox(of: owner),
           let inbox = try? Self.helloInbox(base: base, identity: owner) {
            inboxes[mailbox] = inbox
            return (inboxes, mailbox)
        }
        return (inboxes, nil)
    }

    /// The hello mailbox's loop. Anyone who holds the invite can write there, so an arrival is
    /// read and acknowledged on its own, and a pass follows only when someone added here said
    /// hello (``takeHellosOutsideAPass()``): never a pass per arrival.
    private func listen(toHellos inbox: SyncRelayTransport) async {
        var relay = inbox
        relay.wait = 25
        var newest: String?
        var failures = 0
        while !Task.isCancelled {
            do {
                if let seen = try await relay.waitForItems(after: newest) {
                    newest = seen
                    await takeHellosOutsideAPass()
                    try? await Task.sleep(for: .seconds(1))
                }
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                try? await Task.sleep(for: SyncRelayTransport.listenerBackoff(failures: failures, after: error))
            }
        }
    }

    /// One mailbox's loop: when something newer than the newest seen arrives, a pass that reads
    /// the paired people's mailboxes whatever the once-a-minute limit says.
    private func listen(toPerson inbox: SyncRelayTransport) async {
        var relay = inbox
        relay.wait = 25
        var newest: String?
        var failures = 0
        while !Task.isCancelled {
            do {
                if let seen = try await relay.waitForItems(after: newest) {
                    newest = seen
                    linkPolledAt = 0
                    await pass()
                    try? await Task.sleep(for: .seconds(1))
                }
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                try? await Task.sleep(for: SyncRelayTransport.listenerBackoff(failures: failures, after: error))
            }
        }
    }
}
