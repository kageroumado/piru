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
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func load() async {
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
            log.error("Device list unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    /// Signs `device`'s removal into the record. Nothing is sealed to it from the next pass on.
    func remove(_ device: SyncDeviceID) async {
        guard let context = await SyncCoordinator.shared.joinContext,
              var record = context.members.record(for: context.journal)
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
            guard var record = context.members.record(for: context.journal) else { throw SyncJoinProblem.unavailable }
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

/// Join with a Code, on the new device: turns sync on, meets the other device at the code's
/// slot, shows the words, then waits for the welcome and joins the journal it names.
@Observable
final class SyncJoinModel {
    enum Phase: Hashable {
        case entering
        case connecting
        case confirming(SyncJoinConfirmation)
        case joined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.entering
    private(set) var invalidCode = false
    private var exchange: Task<Void, Never>?
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    var isWorking: Bool {
        switch phase {
        case .connecting, .confirming: true
        default: false
        }
    }

    func join(_ text: String) {
        guard let code = SyncJoinCode(parsing: text) else {
            invalidCode = true
            return
        }
        invalidCode = false
        phase = .connecting
        exchange = Task(name: "Join with a code") { await run(code) }
    }

    func cancel() {
        exchange?.cancel()
    }

    private func run(_ code: SyncJoinCode) async {
        UserDefaults.standard.set(true, forKey: SyncCoordinator.enabledKey)
        await SyncCoordinator.shared.applySwitch()
        guard let context = await SyncCoordinator.shared.joinContext,
              let link = SyncJoinLink.current(identity: context.identity)
        else { return phase = .stopped(.unavailable) }
        let me = SyncJoinParty(context.identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        let deadline = ContinuousClock.now + SyncJoinCode.lifetime
        do {
            let confirmation = try await SyncJoinExchange.guest(
                code: code, machine: SyncJoinGuest(me: me), rendezvous: link.rendezvous, until: deadline,
            )
            phase = .confirming(confirmation)
            let verified = try await welcome(for: confirmation, from: link.inbox, until: deadline)
            try context.members.install(verified, device: context.identity.device, stateDirectory: context.stateDirectory)
            await SyncCoordinator.shared.restart()
            phase = .joined
        } catch is CancellationError {
            return
        } catch SyncJoinFailure.expired {
            phase = .stopped(.expired)
        } catch is SignedSyncJoinWelcome.OpenError {
            phase = .stopped(.notAdmitted)
        } catch {
            log.error("Join stopped: \(String(describing: error), privacy: .public)")
            phase = .stopped(.failed)
        }
    }

    /// Waits for the other device's welcome and checks it against the words both showed. A
    /// welcome that fails the check ends the join; the code is spent by then.
    private func welcome(
        for confirmation: SyncJoinConfirmation, from inbox: any SyncJoinWelcomeInbox, until deadline: ContinuousClock.Instant,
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
