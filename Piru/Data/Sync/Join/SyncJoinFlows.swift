import CryptoKit
import Foundation
import os

/// Why a join screen stopped, in the terms its copy needs.
nonisolated enum SyncJoinProblem: Error, Hashable, Sendable {
    /// This build links nowhere, or sync could not start (the Keychain locked).
    case unavailable
    case invalidCode
    case expired
    /// The exchange failed: a wrong code, a third device, a message out of order.
    case failed
    /// The welcome arrived but did not check out against the confirmed words.
    case notAdmitted
}

/// The devices of the journal this device syncs, for Settings ▸ Data & Backup ▸ Sync, and the
/// removal of one. The first device to show the list founds the journal's record.
@Observable
final class SyncDevicesModel {
    static let shared = SyncDevicesModel()

    private(set) var devices: [SyncMembershipRecord.Member] = []
    private(set) var thisDevice: SyncDeviceID?
    /// This device's membership record is there and cannot be read: sync is off until Reset Sync.
    private(set) var unreadable = false
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func load() async {
        unreadable = await SyncCoordinator.shared.membershipUnreadable
        guard let context = await SyncCoordinator.shared.joinContext else {
            devices = []
            thisDevice = nil
            return
        }
        do {
            let record = try context.members.foundIfNeeded(
                journal: context.journal, owner: context.owner, identity: context.identity,
                name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            )
            devices = try record.resolve().active
            thisDevice = context.identity.device
        } catch {
            unreadable = error is SyncMembershipStore.Unreadable
            log.error("Device list unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    /// Signs `device`'s removal into the record. Nothing is sealed to it from the next pass on.
    func remove(_ device: SyncDeviceID) async {
        guard let context = await SyncCoordinator.shared.joinContext,
              var record = try? context.members.record(for: context.journal)
        else { return }
        do {
            try record.remove(device, by: context.identity, now: HybridClock.millis(Date()))
            try context.members.save(record)
        } catch {
            log.error("Device not removed: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncCoordinator.shared.pass()
    }

    /// Reset Sync: a fresh journal from this device's data, which the other devices join again.
    func reset() async {
        do {
            try await SyncCoordinator.shared.resetSync()
        } catch {
            log.error("Sync not reset: \(String(describing: error), privacy: .public)")
        }
        await load()
    }
}

/// Add a Device, on the device that has the journal: shows a code, waits for the new device,
/// asks whether the words match, and on a match admits it and sends its welcome.
@Observable
final class SyncAddDeviceModel {
    enum Phase: Hashable {
        case starting
        case showing(SyncJoinCode, expires: Date)
        case confirming(SyncJoinConfirmation)
        case adding
        case added(name: String)
        case declined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.starting
    private var exchange: Task<Void, Never>?
    private var context: SyncCoordinator.JoinContext?
    private var link: SyncJoinLink?
    private var code: SyncJoinCode?
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func start() async {
        guard case .starting = phase else { return }
        guard let context = await SyncCoordinator.shared.joinContext,
              let link = SyncJoinLink.current(identity: context.identity)
        else { return phase = .stopped(.unavailable) }
        do {
            _ = try context.members.foundIfNeeded(
                journal: context.journal, owner: context.owner, identity: context.identity,
                name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            )
        } catch {
            return phase = .stopped(.unavailable)
        }
        let code = SyncJoinCode.random()
        let me = SyncJoinParty(context.identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        self.context = context
        self.link = link
        self.code = code
        phase = .showing(code, expires: Date().addingTimeInterval(600))
        let deadline = ContinuousClock.now + SyncJoinCode.lifetime
        exchange = Task(name: "Add a device") {
            do {
                let confirmation = try await SyncJoinExchange.host(
                    code: code, me: me, journal: context.journal, rendezvous: link.rendezvous, until: deadline,
                )
                phase = .confirming(confirmation)
            } catch is CancellationError {
                return
            } catch SyncJoinFailure.expired {
                phase = .stopped(.expired)
            } catch {
                log.error("Join stopped: \(String(describing: error), privacy: .public)")
                phase = .stopped(.failed)
            }
        }
    }

    /// "They Match": admits the new device and sends it the welcome.
    func match() async {
        guard case let .confirming(confirmation) = phase, let context, let link, let code else { return }
        phase = .adding
        do {
            guard var record = try context.members.record(for: context.journal) else { throw SyncJoinProblem.unavailable }
            let welcome = try SyncJoinAdmission.admit(
                confirmation, into: &record, identity: context.identity, now: HybridClock.millis(Date()),
            )
            try context.members.save(record)
            try await link.delivery.deliver(welcome, to: confirmation.guest)
            try? await link.rendezvous.spend(code.slot)
            phase = .added(name: confirmation.guest.name)
        } catch {
            log.error("Device not added: \(String(describing: error), privacy: .public)")
            try? await link.rendezvous.spend(code.slot)
            phase = .stopped(.failed)
        }
        await SyncDevicesModel.shared.load()
        await SyncCoordinator.shared.pass()
    }

    /// "They Don't Match": spends the code, so whoever is on the other end gets nothing.
    func decline() async {
        exchange?.cancel()
        phase = .declined
        if let link, let code {
            try? await link.rendezvous.spend(code.slot)
        }
    }

    /// Cancel, or the sheet closing: ends the exchange and spends the code unless it is done.
    func cancel() {
        exchange?.cancel()
        switch phase {
        case .added, .declined, .stopped: return
        default: break
        }
        phase = .declined
        guard let link, let code else { return }
        Task(name: "Spend a join code") { try? await link.rendezvous.spend(code.slot) }
    }
}

/// What a join on this device runs over: the link to the other device, this device as the code
/// exchange names it, and what installs the welcome once the person confirms.
struct SyncJoinSetup {
    let link: SyncJoinLink
    let me: SyncJoinParty
    /// Saves the joined journal's record and sync state, turns sync on and starts it.
    let install: (VerifiedSyncJoinWelcome) async throws -> Void

    /// This device's setup, with sync off or on. Turns nothing on.
    static func current() async -> Self? {
        guard let (identity, stateDirectory) = try? await SyncCoordinator.shared.joinSetup(),
              let link = SyncJoinLink.current(identity: identity)
        else { return nil }
        let me = SyncJoinParty(identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        return Self(link: link, me: me) { verified in
            try SyncMembershipStore(stateDirectory: stateDirectory)
                .install(verified, device: identity.device, stateDirectory: stateDirectory)
            UserDefaults.standard.set(true, forKey: SyncCoordinator.enabledKey)
            await SyncCoordinator.shared.restart()
        }
    }
}

/// Join with a Code, on the new device. A code, typed, scanned or from a link, only fills the
/// field: the exchange starts when the person taps Join. Both devices then show the three words
/// and the other's name, and nothing is installed, turned on or sent until the person taps
/// They Match here, whatever the other device does.
@Observable
final class SyncJoinModel {
    enum Phase: Hashable {
        case entering
        case connecting
        /// The words are up; the person compares them and the other device's name.
        case confirming(SyncJoinConfirmation)
        /// They Match: waiting for the other device's welcome, then joining.
        case joining(SyncJoinConfirmation)
        case joined
        case declined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.entering
    private(set) var invalidCode = false
    private var task: Task<Void, Never>?
    private var deadline = ContinuousClock.now
    private var setup: SyncJoinSetup?
    private let makeSetup: () async -> SyncJoinSetup?
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    init(setup: @escaping () async -> SyncJoinSetup? = { await SyncJoinSetup.current() }) {
        makeSetup = setup
    }

    var isWorking: Bool {
        switch phase {
        case .connecting, .joining: true
        default: false
        }
    }

    /// The person tapped Join: meets the other device at the code's slot and shows the words.
    func join(_ text: String) {
        guard let code = SyncJoinCode(parsing: text) else {
            invalidCode = true
            return
        }
        invalidCode = false
        phase = .connecting
        deadline = ContinuousClock.now + SyncJoinCode.lifetime
        task = Task(name: "Join with a code") { await exchange(code) }
    }

    /// The person tapped They Match: takes the welcome, checks it against the words, and joins.
    func match() {
        guard case let .confirming(confirmation) = phase, let setup else { return }
        phase = .joining(confirmation)
        task = Task(name: "Join the journal") { await accept(confirmation, setup: setup) }
    }

    /// The person tapped They Don't Match: nothing is installed, and a welcome that arrives is left unread.
    func decline() {
        task?.cancel()
        phase = .declined
    }

    func cancel() {
        task?.cancel()
    }

    private func exchange(_ code: SyncJoinCode) async {
        guard let setup = await makeSetup() else { return phase = .stopped(.unavailable) }
        self.setup = setup
        do {
            let confirmation = try await SyncJoinExchange.guest(
                code: code, machine: SyncJoinGuest(me: setup.me), rendezvous: setup.link.rendezvous, until: deadline,
            )
            phase = .confirming(confirmation)
        } catch {
            stop(error)
        }
    }

    private func accept(_ confirmation: SyncJoinConfirmation, setup: SyncJoinSetup) async {
        do {
            let verified = try await welcome(for: confirmation, from: setup.link.inbox)
            try Task.checkCancellation()
            try await setup.install(verified)
            phase = .joined
        } catch {
            stop(error)
        }
    }

    private func stop(_ error: any Error) {
        switch error {
        case is CancellationError:
            return
        case SyncJoinFailure.expired:
            phase = .stopped(.expired)
        case is SignedSyncJoinWelcome.OpenError:
            phase = .stopped(.notAdmitted)
        default:
            log.error("Join stopped: \(String(describing: error), privacy: .public)")
            phase = .stopped(.failed)
        }
    }

    /// Waits for the other device's welcome and checks it against the words both showed. A
    /// welcome that fails the check ends the join; the code is spent by then.
    private func welcome(
        for confirmation: SyncJoinConfirmation, from inbox: any SyncJoinWelcomeInbox,
    ) async throws -> VerifiedSyncJoinWelcome {
        while ContinuousClock.now < deadline {
            if let signed = try await inbox.takeWelcome(for: confirmation.guest.device) {
                return try signed.open(confirmation)
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw SyncJoinFailure.expired
    }
}
