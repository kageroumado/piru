import Foundation
import os

/// The people the owner's journal is shared with and the journals shared with the owner, for
/// Settings ▸ Sharing and a person's page there: sharing, stopping, leaving and removing.
@Observable
final class SyncPeopleModel {
    static let shared = SyncPeopleModel()

    private(set) var status = SyncLinkedStatus()
    /// The people a share, a stop or a leave is under way for.
    private(set) var working: Set<UUID> = []
    /// Why the last share, accept, stop or leave failed, for each person it failed for; the next
    /// one for them clears it.
    private(set) var failures: [UUID: Failure] = [:]
    /// The people this journal goes to or comes from, as of the last ``load()``: what Your
    /// Devices draws and names when turning the switch off.
    private(set) var wirePeople: [SyncWirePerson] = []
    /// The screens in ``refreshWhileVisible()`` now; the one refresh loop runs while any is.
    @ObservationIgnored private var visibleScreens = 0
    @ObservationIgnored private var refreshLoop: Task<Void, Never>?

    /// Why a share, an accept, a stop or a leave did not go through: something on this device,
    /// which trying again leaves as it is, or the way to the relay.
    nonisolated enum Failure: Hashable, Sendable {
        /// Sync is off or could not start on this device.
        case syncOff
        /// Sync turned on for the share and waits for the answer to the merge question
        /// (``SyncDevicesModel/accountMerge``): this device holds entries and the account
        /// already has a journal.
        case awaitsMerge
        /// This device holds no pairing with the person.
        case notPaired
        /// This device is no longer one of the journal's devices.
        case notAMember
        /// The journal is shared with as many people as it can be.
        case full
        /// Another failure on this device: a record that would not sign or save.
        case local
        /// The relay could not be reached, or refused the request (``SyncRelayError``).
        case transport

        /// The failure is this device's own, so the connection is not what to check.
        var isLocal: Bool {
            self != .transport
        }

        init(_ error: any Error) {
            switch error {
            case SyncCoordinator.LinkingError.notRunning: self = .syncOff
            case SyncCoordinator.LinkingError.awaitsMerge: self = .awaitsMerge
            case SyncCoordinator.LinkingError.notPaired: self = .notPaired
            case SyncLinksRecord.SignError.notAMember, SyncMembershipRecord.SignError.notAMember: self = .notAMember
            case SyncLinksRecord.SignError.full: self = .full
            case is SyncRelayError, is URLError: self = .transport
            default: self = .local
            }
        }
    }
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func load() async {
        let loaded = await (try? SyncCoordinator.shared.linkedStatus()) ?? SyncLinkedStatus()
        // The visible refresh runs every few seconds: an unchanged status redraws nothing.
        if loaded != status {
            status = loaded
        }
        let wire = Self.wirePeople(in: status, directory: ProfileDirectory.shared)
        if wire != wirePeople {
            wirePeople = wire
        }
    }

    private static func wirePeople(in status: SyncLinkedStatus, directory: ProfileDirectory) -> [SyncWirePerson] {
        let gets = Set(status.sharedWith)
        let gives = status.sharers
        return gets.union(gives).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            directory.person(id: id).map {
                SyncWirePerson(id: id, profile: $0.profile, gets: gets.contains(id), gives: gives.contains(id))
            }
        }
    }

    /// The merge question was answered: the shares that waited on it can be tried again.
    func mergeAnswered() {
        failures = failures.filter { $0.value != .awaitsMerge }
    }

    /// How often a screen that shows who shares with whom syncs while it is open.
    static let visibleRefresh: Duration = .seconds(5)

    /// Run in the `.task` of a screen that shows who shares with whom, or which devices hold the
    /// journal: loads the status, then keeps syncing with the paired people and loading again,
    /// the device list included, until the screen goes. Screens open side by side share one
    /// loop. A person's mailbox is otherwise read once a minute at most, and only when a pass runs.
    func refreshWhileVisible() async {
        visibleScreens += 1
        defer {
            visibleScreens -= 1
            if visibleScreens == 0 {
                refreshLoop?.cancel()
                refreshLoop = nil
            }
        }
        await load()
        if refreshLoop == nil, !Task.isCancelled {
            refreshLoop = Task(name: "Sync while a sharing screen is open") {
                while !Task.isCancelled {
                    await SyncCoordinator.shared.passReadingPeople()
                    guard !Task.isCancelled else { return }
                    await load()
                    await SyncDevicesModel.shared.load()
                    try? await Task.sleep(for: Self.visibleRefresh)
                }
            }
        }
        // Held until the screen's task is cancelled; the loop above does the work. A stream
        // nothing feeds ends on cancellation, with nothing waking in between.
        let (held, feed) = AsyncStream<Never>.makeStream()
        for await _ in held {}
        feed.finish()
    }

    /// What `person` reads of the owner's journal now, or `nil` when it is not shared with them.
    func scope(of person: UUID) -> SyncShareScope? {
        status.shares[person]?.scope
    }

    /// When sharing with `person` began.
    func since(_ person: UUID) -> Date? {
        status.shares[person].flatMap { share in
            share.scope.map { _ in Date(timeIntervalSince1970: TimeInterval(share.since) / 1000) }
        }
    }

    /// Shared with `person`, who has not opened Piru since.
    func isWaiting(on person: UUID) -> Bool {
        status.pending[person] != nil
    }

    /// What `person` sees of the owner's journal, counting an invite they have not received yet.
    func sees(_ person: UUID) -> SyncShareScope? {
        status.sees(person)
    }

    /// The people the owner's journal is shared with now, by pairing id.
    var sharedWith: [UUID] {
        status.sharedWith
    }

    /// How many people read the owner's journal through this device's sync, for the dialog that
    /// turns sync off: they stop receiving from this device.
    var sharedWithCount: Int {
        status.sharedWith.count
    }

    /// How many people's journals this device reads, for the same dialog: it stops receiving theirs.
    var readsFromCount: Int {
        status.sharers.count
    }

    /// Whether `person` shares their journal with the owner.
    func sharesWithOwner(_ person: UUID) -> Bool {
        status.linked.contains { $0.sharer == person }
    }

    /// Shares the journal with `person`, turning sync on first when it is off. With someone already
    /// shared with, it changes what they read to `scope`. `true` when the share was made.
    @discardableResult
    func share(with person: UUID, scope: SyncShareScope) async -> Bool {
        await run(for: person, "Journal not shared") {
            try await startSync()
            try await SyncCoordinator.shared.share(with: person, scope: scope)
        }
    }

    /// Accepts the journal `person` shares with the owner, turning sync on first when it is off:
    /// their invite waits in the mailbox the two paired devices share, which only a running sync
    /// reads. `true` once their journal is on this device; `false` when no invite of theirs has
    /// arrived yet, and the next pass looks again.
    @discardableResult
    func accept(from person: UUID) async -> Bool {
        await run(for: person, "Shared journal not accepted") {
            try await startSync()
            await SyncCoordinator.shared.passReadingPeople()
        }
        return sharesWithOwner(person)
    }

    /// Someone was just added on this device. Adding someone turns Send & Receive Journal on, or
    /// what they share could never arrive: an invite is read only while it runs. `true` asks
    /// first instead: the switch was turned off by hand while this journal had other devices
    /// (``SyncCoordinator/offWithDevicesKey``). `false` when it was on already, is on now, or
    /// this journal exchanges nothing (the decoy, another profile).
    func personAdded() async -> Bool {
        let step = AddedPersonSwitch.step(
            offersSync: ProfileDirectory.shared.syncsOwnerJournal, isOn: SyncCoordinator.isEnabled,
            turnedOffByHand: UserDefaults.standard.bool(forKey: SyncCoordinator.offWithDevicesKey),
        )
        if step == .turnOn {
            await SyncDevicesModel.shared.turnOn()
        } else if step == .leave {
            // The pass sends the owner's card to the person added.
            Task(name: "Sync after adding someone") { await SyncCoordinator.shared.pass() }
        }
        return step == .ask
    }

    /// Sync running for a share; the device list shows the switch it turned on.
    private func startSync() async throws {
        let name = SyncDeviceInfo.name
        do {
            if try await SyncCoordinator.shared.runForSharing(deviceName: name).startedSync {
                await SyncDevicesModel.shared.load()
            }
        } catch {
            // The switch is on and waits for the merge answer, which the device list asks for.
            await SyncDevicesModel.shared.load()
            throw error
        }
    }

    func stopSharing(with person: UUID) async {
        await run(for: person, "Sharing not stopped") {
            try await SyncCoordinator.shared.stopSharing(with: person)
        }
    }

    /// Leave: stops following the journal `sharer` shares with the owner. What the owner logged
    /// into it stays with them, and the sharer's devices stop sending.
    func leave(_ sharer: UUID) async {
        await run(for: sharer, "Journal not left") {
            try await SyncCoordinator.shared.leave(sharer)
        }
    }

    /// What unpairing `person` asks of sync while they are still paired: sharing with them stops,
    /// the journal they share is left, and the pairings other owner devices sent for them are
    /// forgotten here. Throws ``UnpairError/syncNotStopped`` when the stop or the leave failed, so
    /// the person stays paired, and still reachable for a retry, while sync still sends to them.
    func unpair(_ person: UUID) async throws {
        // Asked of the saved records, whichever profile is open: a share this screen cannot
        // see would otherwise go on with nobody listed to stop it for.
        guard let involved = try? await SyncCoordinator.shared.sharesOrFollows(person) else {
            throw UnpairError.syncNotStopped
        }
        if involved {
            await load()
            if scope(of: person) != nil || isWaiting(on: person) {
                await stopSharing(with: person)
            }
            if sharesWithOwner(person) {
                await leave(person)
            }
            guard failures[person] == nil, await (try? SyncCoordinator.shared.sharesOrFollows(person)) == false else {
                throw UnpairError.syncNotStopped
            }
        }
        do {
            try SyncAdoptedPairings.shared.forget(person: person)
        } catch {
            log.error("Pairings not forgotten: \(String(describing: error), privacy: .public)")
        }
    }

    enum UnpairError: Error {
        /// Sharing with the person, or following their journal, could not be ended, or this
        /// device could not read whether it shares with them.
        case syncNotStopped
    }

    /// Runs one action for `person`; `true` when it went through. An action already running for
    /// them makes this one `false` without a failure.
    @discardableResult
    private func run(for person: UUID, _ failure: String, _ body: () async throws -> Void) async -> Bool {
        guard !working.contains(person) else { return false }
        working.insert(person)
        defer { working.remove(person) }
        var done = false
        do {
            try await body()
            failures[person] = nil
            done = true
        } catch {
            let reason = Failure(error)
            failures[person] = reason
            log.error(
                "\(failure, privacy: .public) (\(String(describing: reason), privacy: .public)): \(String(describing: error), privacy: .public)",
            )
        }
        await load()
        return done
    }
}

/// What adding a person does to Send & Receive Journal.
nonisolated enum AddedPersonSwitch: Equatable, Sendable {
    /// On already, or this journal exchanges nothing (the decoy, another profile).
    case leave
    /// Off: adding someone turns it on.
    case turnOn
    /// Turned off by hand while the journal had other devices: the owner is asked.
    case ask

    static func step(offersSync: Bool, isOn: Bool, turnedOffByHand: Bool) -> Self {
        guard offersSync, !isOn else { return .leave }
        return turnedOffByHand ? .ask : .turnOn
    }
}
