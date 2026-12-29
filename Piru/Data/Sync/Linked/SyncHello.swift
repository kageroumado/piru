import CryptoKit
import Foundation
import os
import Synchronization

/// Someone who took the owner's invite and said hello (``SyncPersonLink/Message/hello(_:)``):
/// who they are, as an invite of theirs would say it, kept until the owner adds them or says no.
nonisolated struct SyncIntroduction: Codable, Hashable, Identifiable, Sendable {
    let person: UUID
    /// Their X25519 pairing key, raw, which their hello proved they hold.
    let key: Data
    let name: String
    let avatar: ProfileAvatar
    let receivedAt: Date
    /// The question whether to add them was raised once already.
    var asked = false

    var id: UUID {
        person
    }

    /// Their invite, as if they had sent one.
    var code: PairingCode {
        PairingCode(personID: person, publicKey: key, name: name, avatar: avatar)
    }
}

/// What saying hello keeps on this device, in the sync state (`hello/`), so it goes with the
/// rest when sync starts over:
/// - the hellos this device owes: the people it added from an invite that named a hello
///   mailbox, until the hello is sent;
/// - the mailbox each of those hellos went to, for as long as it is kept here: the only one a
///   later link naming that person is answered at;
/// - the introductions: the people whose hello arrived, until the owner answers;
/// - when the owner's invite was last on screen, which is how long the hello mailbox is read
///   while sync is off;
/// - when the question about an introduction was last raised unasked, which bounds how often
///   anyone holding the invite can put a sheet on screen.
///
/// The main actor (the add screens) and sync's actor both write, so every change is made under
/// one lock.
nonisolated struct SyncHelloStore: Sendable {
    static let shared = SyncHelloStore(directory: ProfileRegistry.containerURL.appending(path: "Sync").appending(path: "hello"))

    let directory: URL

    /// The hello mailbox the owner's add of `person` used.
    struct Greeted: Codable, Hashable, Sendable {
        let person: UUID
        let mailbox: String
    }

    /// The greeted mailboxes kept: more people than anyone adds.
    static let maxGreeted = 256

    /// A hello to send: to `mailbox`, about the owner, for the person filed as `person`.
    struct Owed: Codable, Hashable, Sendable {
        let person: UUID
        let mailbox: String
        let since: Date
    }

    /// How long a hello is owed, an introduction waits, and the hello mailbox is read after the
    /// invite was last shown: as long as the relay keeps an item.
    static let lifetime: TimeInterval = 30 * 86400
    /// The most introductions kept. Past it the oldest the owner was already asked about goes
    /// first, then the oldest.
    static let maxIntroductions = 8
    /// The most questions raised unasked within ``raiseWindow``; further introductions wait in
    /// the list.
    static let maxRaises = 3
    static let raiseWindow: TimeInterval = 86400

    private static let lock = Mutex(())

    private var owedFile: URL {
        directory.appending(path: "owed.json")
    }

    private var greetedFile: URL {
        directory.appending(path: "greeted.json")
    }

    private var introductionsFile: URL {
        directory.appending(path: "introductions.json")
    }

    private var shownFile: URL {
        directory.appending(path: "invite-shown")
    }

    private var raisedFile: URL {
        directory.appending(path: "raised.json")
    }

    // MARK: Hellos owed

    /// The hellos still to send, oldest first.
    func owed(now: Date = .now) -> [Owed] {
        read([Owed].self, from: owedFile).filter { now.timeIntervalSince($0.since) < Self.lifetime }
    }

    /// The owner added `person` from an invite naming `mailbox`: they are told on the next pass.
    func owe(_ person: UUID, mailbox: String, now: Date = .now) {
        change([Owed].self, in: owedFile) { kept in
            kept.filter { $0.person != person && now.timeIntervalSince($0.since) < Self.lifetime }
                + [Owed(person: person, mailbox: mailbox, since: now)]
        }
    }

    /// The hello to `person` was sent, or they are no longer added here.
    func settle(_ person: UUID) {
        change([Owed].self, in: owedFile) { $0.filter { $0.person != person } }
    }

    // MARK: Mailboxes greeted

    /// The mailbox the owner's add of `person` said hello to.
    func greeted(_ person: UUID) -> String? {
        read([Greeted].self, from: greetedFile).last { $0.person == person }?.mailbox
    }

    /// Whether a link naming `person`, who is added here, is answered at `mailbox`: only at the
    /// one the owner's own add said hello to.
    func answers(_ mailbox: String?, for person: UUID) -> Bool {
        guard let mailbox else { return false }
        return greeted(person) == mailbox
    }

    /// `person` is no longer added here: nothing is owed them, and no mailbox is kept for them.
    func forget(_ person: UUID) {
        settle(person)
        change([Greeted].self, in: greetedFile) { $0.filter { $0.person != person } }
    }

    /// The owner added `person` from an invite naming `mailbox`. The newest ``maxGreeted`` are kept.
    func greet(_ person: UUID, mailbox: String) {
        change([Greeted].self, in: greetedFile) { kept in
            Array((kept.filter { $0.person != person } + [Greeted(person: person, mailbox: mailbox)]).suffix(Self.maxGreeted))
        }
    }

    // MARK: Introductions

    /// The people waiting for the owner's answer, oldest first.
    func introductions(now: Date = .now) -> [SyncIntroduction] {
        read([SyncIntroduction].self, from: introductionsFile).filter { now.timeIntervalSince($0.receivedAt) < Self.lifetime }
    }

    /// Keeps `introduction`, in place of an earlier one from the same person under the same key.
    /// The first key a person id arrives under holds that id until the owner answers: a hello is
    /// proof of a key and of nothing else, so a later one under another key is someone else's
    /// claim to the id and is left out. Answers whether it says something the kept one did not:
    /// a new person, name or avatar.
    @discardableResult
    func introduce(_ introduction: SyncIntroduction) -> Bool {
        var isNew = false
        change([SyncIntroduction].self, in: introductionsFile) { kept in
            let live = kept.filter { introduction.receivedAt.timeIntervalSince($0.receivedAt) < Self.lifetime }
            if let same = live.first(where: { $0.person == introduction.person }) {
                let saysMore = same.name != introduction.name || same.avatar != introduction.avatar
                guard same.key == introduction.key, saysMore else { return live }
            }
            isNew = true
            var next = live.filter { $0.person != introduction.person } + [introduction]
            while next.count > Self.maxIntroductions {
                next.remove(at: next.firstIndex(where: \.asked) ?? 0)
            }
            return next
        }
        return isNew
    }

    /// The owner answered about `person`, or added them another way.
    func removeIntroduction(_ person: UUID) {
        change([SyncIntroduction].self, in: introductionsFile) { $0.filter { $0.person != person } }
    }

    /// The question about `person` was raised.
    func markAsked(_ person: UUID) {
        change([SyncIntroduction].self, in: introductionsFile) { kept in
            kept.map { introduction in
                var copy = introduction
                if copy.person == person { copy.asked = true }
                return copy
            }
        }
    }

    /// Whether a question may be raised unasked at `now`, which counts it when it may.
    func takeRaise(now: Date = .now) -> Bool {
        var allowed = false
        change([Date].self, in: raisedFile) { kept in
            let recent = kept.filter { now.timeIntervalSince($0) < Self.raiseWindow }
            guard recent.count < Self.maxRaises else { return recent }
            allowed = true
            return recent + [now]
        }
        return allowed
    }

    // MARK: The invite on screen

    /// The owner's invite, naming the hello mailbox, was on screen.
    func inviteShown(now: Date = .now) {
        Self.lock.withLock { _ in
            write(now, to: shownFile)
        }
    }

    /// Whether a hello may still be on its way to an invite the owner showed.
    func awaitsHellos(now: Date = .now) -> Bool {
        guard let data = try? Data(contentsOf: shownFile), let shown = try? JSONDecoder().decode(Date.self, from: data) else { return false }
        return now.timeIntervalSince(shown) < Self.lifetime
    }

    // MARK: Files

    private func read<Value: Decodable>(_: [Value].Type, from file: URL) -> [Value] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Value].self, from: $0) } ?? []
    }

    private func change<Value: Codable & Equatable>(_ type: [Value].Type, in file: URL, _ body: ([Value]) -> [Value]) {
        Self.lock.withLock { _ in
            let kept = read(type, from: file)
            let next = body(kept)
            guard next != kept else { return }
            write(next, to: file)
        }
    }

    private func write(_ value: some Encodable, to file: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}

/// A hello as this device takes it, on the main actor, where the people are filed.
@MainActor
enum SyncHelloIntake {
    /// What a hello came to.
    enum Outcome: Equatable, Sendable {
        /// From someone added here under that key: they added the owner again, and are owed the
        /// owner's card again.
        case known
        /// From someone new: kept for the owner's answer. `isNew` when it says something the
        /// kept introduction did not.
        case introduced(isNew: Bool)
        /// From a profile of this device, with no name left once cleaned, or under the id of
        /// someone added here with another key.
        case dropped
    }

    /// The owner's identity, whose hello mailbox this device reads. `nil` while the decoy journal
    /// shows, the files cannot be read, or the owner never made an invite.
    static func ownerIdentity(directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared) -> ShareIdentity? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable else { return nil }
        return identities.existingIdentity(for: owner.id)
    }

    /// Takes `hello`. A person added here is replaced only by an invite the owner takes in hand
    /// (``InviteIntake``), which says the key changed: a hello under their id with another key
    /// could be anyone who holds the owner's invite and knows that id, and is dropped. When
    /// `openedWith` is the owner's rotated current identity and the sender is already filed under
    /// that key, the hello proves they hold the current key (``SyncPairingAcknowledgments``).
    static func take(
        _ hello: SyncPersonLink.Hello, openedWith identity: ShareIdentity? = nil,
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        store: SyncHelloStore = .shared, acknowledgments: SyncPairingAcknowledgments = .shared,
        now: Date = .now,
    ) -> Outcome {
        let name = PairingCode.cleanName(hello.card.name)
        let isOwn = directory.profiles.contains { identities.existingIdentity(for: $0.id)?.personID == hello.person }
        guard !name.isEmpty, !isOwn, hello.person != PiruProfile.legacyOwnerID else { return .dropped }
        if let filed = directory.person(id: hello.person) {
            guard filed.publicKey == hello.key else { return .dropped }
            store.removeIntroduction(hello.person)
            if let identity, identities.epoch(for: directory.owner.id) > 0,
               identities.existingIdentity(for: directory.owner.id)?.publicKey.rawRepresentation == identity.publicKey.rawRepresentation {
                _ = try? acknowledgments.record(hello.person, key: identity.publicKey.rawRepresentation)
            }
            return .known
        }
        let introduction = SyncIntroduction(
            person: hello.person, key: hello.key, name: name,
            avatar: PairingCode.cleanAvatar(hello.card.avatar, name: name), receivedAt: now,
        )
        return .introduced(isNew: store.introduce(introduction))
    }

    /// The owner added `person` from `code`. When the code names a hello mailbox and the person
    /// is paired as the owner, sync owes them a hello, and they need no invite back. Answers
    /// whether it does.
    @discardableResult
    static func owe(
        for code: PairingCode, person: PiruPerson, directory: ProfileDirectory = .shared, store: SyncHelloStore = .shared,
    ) -> Bool {
        guard let mailbox = code.hello, directory.syncsOwnerJournal, (person.pairedAs ?? directory.owner.id) == directory.owner.id
        else { return false }
        store.owe(person.id, mailbox: mailbox)
        store.greet(person.id, mailbox: mailbox)
        return true
    }

    /// The owner opened the invite of `person`, who is added here already. They are told again
    /// only at the mailbox the owner's own add said hello to. Never at another: an invite's
    /// mailbox cannot be checked against its key, so a link made from someone's invite with a
    /// mailbox of the maker's choosing would otherwise learn, from a hello arriving, that this
    /// device has them added.
    @discardableResult
    static func oweAgain(
        for code: PairingCode, person: PiruPerson, directory: ProfileDirectory = .shared, store: SyncHelloStore = .shared,
    ) -> Bool {
        guard store.answers(code.hello, for: person.id) else { return false }
        return owe(for: code, person: person, directory: directory, store: store)
    }
}

nonisolated extension SyncMembershipStore {
    /// Forgets the card last sent to each of `people`, so the next pass sends it again.
    func forgetCardsSent(to people: Set<UUID>) throws {
        let kept = cardsSent()
        let next = kept.filter { !people.contains($0.key) }
        guard next != kept else { return }
        try setCardsSent(next)
    }
}

extension SyncCoordinator {
    /// What reading the hello mailbox found.
    struct HelloRead: Equatable, Sendable {
        /// The people added here who said hello again: each is owed the owner's card.
        var known: Set<UUID> = []
        /// Whether someone new waits for the owner's answer.
        var introduced = false
    }

    /// The relay hellos travel through: the one sync runs over, or while sync is off the one this
    /// device uses (``SyncServerChoice``).
    private var helloRelay: URL? {
        if let running {
            return (running.transport as? SyncRelayTransport)?.base
        }
        return Self.relayURL
    }

    /// A transport that reads `identity`'s hello mailbox.
    nonisolated static func helloInbox(base: URL, identity: ShareIdentity) throws -> SyncRelayTransport {
        try SyncRelayTransport(
            base: base,
            identity: SyncIdentity(signingKey: SyncPersonLink.helloKey(of: identity), agreementKey: Curve25519.KeyAgreement.PrivateKey()),
            membership: SyncMembership(owner: UUID()),
        )
    }

    /// Sends the hellos this device owes (``SyncHelloStore/owed(now:)``): to each person added
    /// from an invite that named a hello mailbox, the owner's name and avatar sealed with the
    /// pairing keys, so their device can offer the owner to them to add. That person is sent the
    /// owner's card again too. A send that fails is tried again on the next pass.
    func sendHellos(_ running: Running, relay: SyncRelayTransport) async {
        let store = SyncHelloStore.shared
        let owed = store.owed()
        guard !owed.isEmpty else { return }
        let prepared = await MainActor.run { () -> (card: SyncPersonCard, peers: [SyncPairedPeer])? in
            guard let pairings = SyncLinkedMirror.ownPairings(), let card = ProfileDirectory.shared.ownerCard() else { return nil }
            return (card, pairings.compactMap(\.peer))
        }
        guard let prepared else { return }
        let hello = SyncPersonCard(
            name: prepared.card.name, avatarKind: prepared.card.avatarKind, avatarText: prepared.card.avatarText, photo: nil,
        )
        var told: Set<UUID> = []
        for item in owed {
            guard let peer = prepared.peers.first(where: { $0.person == item.person }), let key = peer.publicKey else {
                store.settle(item.person)
                continue
            }
            do {
                let blob = try SyncPersonLink.seal(.hello(hello), from: peer.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [item.mailbox])
                store.settle(item.person)
                told.insert(item.person)
            } catch {
                log.error("Hello not sent: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            try running.members.forgetCardsSent(to: told)
        } catch {
            log.error("Sent cards not recorded: \(String(describing: error), privacy: .public)")
        }
    }

    /// Reads the owner's hello mailbox while sync runs or an invite was shown lately, and takes
    /// each hello (``SyncHelloIntake/take(_:directory:identities:store:now:)``). Everything read
    /// is acknowledged: a blob that is no hello is dropped. Someone new is raised to the owner
    /// from here; the caller sees to the people in `known`.
    @discardableResult
    func readHellos() async -> HelloRead {
        var read = HelloRead()
        guard let base = helloRelay, running != nil || SyncHelloStore.shared.awaitsHellos() else { return read }
        guard let identity = await MainActor.run(body: { SyncHelloIntake.ownerIdentity() }) else { return read }
        do {
            let inbox = try Self.helloInbox(base: base, identity: identity)
            let items = try await inbox.inbox(after: nil, wait: 0)
            guard !items.isEmpty else { return read }
            var raise = false
            for item in items {
                guard let blob = Data(base64URLEncoded: item.blob), let hello = try? SyncPersonLink.openHello(blob, with: identity)
                else { continue }
                switch await MainActor.run(body: { SyncHelloIntake.take(hello, openedWith: identity) }) {
                case .known: read.known.insert(hello.person)
                case let .introduced(isNew):
                    read.introduced = true
                    raise = raise || isNew
                case .dropped: break
                }
            }
            try await inbox.acknowledge(items.map(\.id))
            if read.introduced {
                log.notice("Someone took the owner's invite")
                let asks = raise
                Task(name: "Raise an introduction") { @MainActor in SyncIntroductionsModel.shared.arrived(asks: asks) }
            }
        } catch {
            log.error("Hello mailbox not read: \(String(describing: error), privacy: .public)")
        }
        return read
    }

    /// The hello mailbox's share of a pass: each person who said hello again is sent the
    /// owner's card on the round this asks for.
    func readHellosInPass(_ running: Running) async {
        let read = await readHellos()
        sendCardsAgain(to: read.known, members: running.members)
    }

    /// Forgets the card last sent to each of `people`. Answers whether a pass has cards to send.
    @discardableResult
    func sendCardsAgain(to people: Set<UUID>, members: SyncMembershipStore) -> Bool {
        guard !people.isEmpty else { return false }
        do {
            try members.forgetCardsSent(to: people)
            passes.again = true
            return true
        } catch {
            log.error("Sent cards not recorded: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Run while the owner's invite is on screen: notes that it was shown, takes what waits in
    /// the hello mailbox (the read also makes the mailbox on the relay, which keeps a hello sent
    /// to one it has never heard from for a day only), then keeps a long-poll open on it until the
    /// screen goes, so the person who takes the invite shows up here within seconds, with sync on
    /// or off.
    func watchHellosWhileInviteShows() async {
        SyncHelloStore.shared.inviteShown()
        var newest: String?
        var failures = 0
        await takeHellosOutsideAPass()
        while !Task.isCancelled {
            guard let base = helloRelay, let identity = await MainActor.run(body: { SyncHelloIntake.ownerIdentity() }),
                  var inbox = try? Self.helloInbox(base: base, identity: identity)
            else { return }
            inbox.wait = 25
            do {
                if let seen = try await inbox.waitForItems(after: newest) {
                    newest = seen
                    await takeHellosOutsideAPass()
                }
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                try? await Task.sleep(for: SyncRelayTransport.listenerBackoff(failures: failures, after: error))
            }
        }
    }

    /// Reads the hello mailbox from outside a pass, then runs one when a card is owed again. The
    /// pass runs in a task of its own, since the caller's is cancelled when its screen goes.
    func takeHellosOutsideAPass() async {
        let read = await readHellos()
        guard let members = running?.members, sendCardsAgain(to: read.known, members: members) else { return }
        await Task(name: "Sync pass after a hello") { await self.pass() }.value
    }
}
