import CryptoKit
import Foundation
import os
import SwiftData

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
    /// The new device was removed from this journal before, and still has the identity it had
    /// then: it never heard it was removed, so it has not reset.
    case removedBefore(name: String)

    /// What stopped the old device admitting the new one.
    static func admitting(_ error: any Error, guest: String) -> Self {
        error as? SyncMembershipRecord.SignError == .deviceTaken ? .removedBefore(name: guest) : .failed
    }
}

/// The devices of the journal this device syncs, for Settings ▸ Sharing, with turning sync on and
/// off and the removal of a device. The first device to show the list founds the journal's record.
@Observable
final class SyncDevicesModel {
    static let shared = SyncDevicesModel()

    private(set) var devices: [SyncMembershipRecord.Member] = []
    private(set) var thisDevice: SyncDeviceID?
    /// This device's membership record is there and cannot be read: sync is off until Reset Sync.
    private(set) var unreadable = false
    /// Moves on every ``load()``, so rows reading ``SyncActivity`` read it again.
    private(set) var revision = 0
    /// Active devices of the account's journal besides this one: what Turn On Sync joins.
    private(set) var accountDevices = 0
    /// A removal retired the journal's admission key and none is current, on a build that joins
    /// through the account: Your Devices offers Turn On Automatic Joining.
    private(set) var joiningPaused = false
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    /// Turn On Sync: starts sync here and lists this device as the journal's first.
    func turnOn() async {
        _ = await SyncCoordinator.shared.turnOn()
        await load()
    }

    /// Turn Off Sync: stops sync on this device. Its journal stays; its other devices keep theirs.
    func turnOff() async {
        UserDefaults.standard.set(false, forKey: SyncCoordinator.enabledKey)
        await SyncCoordinator.shared.applySwitch()
        await load()
    }

    func loadAccount() async {
        accountDevices = await SyncCoordinator.shared.accountDeviceCount()
    }

    func load() async {
        revision += 1
        unreadable = await SyncCoordinator.shared.membershipUnreadable
        guard let context = await SyncCoordinator.shared.joinContext else {
            devices = []
            thisDevice = nil
            joiningPaused = false
            return
        }
        do {
            let record = try await SyncCoordinator.shared.foundRecord(context, name: SyncDeviceInfo.name)
            let resolved = try record.resolve()
            devices = resolved.active
            thisDevice = context.identity.device
            joiningPaused = SyncCoordinator.joinsByAccount && SyncSameAccount.isAvailable && SyncSameAccount.isPaused(resolved)
        } catch {
            unreadable = error is SyncMembershipStore.Unreadable
            log.error("Device list unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    /// Signs `device`'s removal into the record, which retires the journal's admission key and
    /// pauses automatic joining. From the next pass on, nothing is sealed to it but the removal
    /// that tells it it was removed.
    func remove(_ device: SyncDeviceID) async {
        guard let context = await SyncCoordinator.shared.joinContext else { return }
        do {
            try SyncSameAccount.remove(
                device, journal: context.journal, in: context.members, by: context.identity,
                now: HybridClock.millis(Date()),
            )
        } catch {
            log.error("Device not removed: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncCoordinator.shared.pass()
    }

    /// Turn On Automatic Joining: a fresh admission key, signed here and left in iCloud Keychain,
    /// so the account's devices join with no code again.
    func resumeJoining() async {
        guard let context = await SyncCoordinator.shared.joinContext else { return }
        do {
            try SyncSameAccount.resumeJoining(
                journal: context.journal, in: context.members, by: context.identity, now: HybridClock.millis(Date()),
            )
        } catch {
            log.error("Automatic joining not turned on: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncCoordinator.shared.pass()
    }

    /// Reset Sync: a fresh journal from this device's data, which the other devices join again.
    func reset() async {
        do {
            try await SyncCoordinator.shared.resetSync(leavingAccount: true)
        } catch {
            log.error("Sync not reset: \(String(describing: error), privacy: .public)")
        }
        await load()
    }
}

/// Add a Device, on the device that has the journal: turns sync on if it is off, shows a code and
/// its QR, waits for the new device, and asks to add it: after the words match for a typed code,
/// or at once for a scanned one whose proofs checked out. On Add it admits the device and sends
/// its welcome.
@Observable
final class SyncAddDeviceModel {
    enum Phase: Hashable {
        case starting
        case showing(SyncJoinInvite, expires: Date)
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
        let running = await SyncCoordinator.shared.joinContext
        let started = if running == nil { await SyncCoordinator.shared.turnOn() } else { running }
        guard let context = started, let link = SyncJoinLink.current(identity: context.identity) else {
            return phase = .stopped(.unavailable)
        }
        do {
            _ = try await SyncCoordinator.shared.foundRecord(context, name: SyncDeviceInfo.name)
        } catch {
            return phase = .stopped(.unavailable)
        }
        let invite = SyncJoinInvite.random()
        let me = SyncJoinParty(context.identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        self.context = context
        self.link = link
        code = invite.code
        phase = .showing(invite, expires: Date().addingTimeInterval(600))
        let deadline = ContinuousClock.now + SyncJoinCode.lifetime
        exchange = Task(name: "Add a device") {
            do {
                let confirmation = try await SyncJoinExchange.host(
                    code: invite.code, secret: invite.secret, me: me, journal: context.journal,
                    rendezvous: link.rendezvous, until: deadline,
                )
                phase = .confirming(confirmation)
            } catch is CancellationError {
                return
            } catch SyncJoinFailure.expired {
                phase = .stopped(.expired)
            } catch SyncJoinFailure.proofMismatch {
                phase = .declined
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
            phase = .stopped(.admitting(error, guest: confirmation.guest.name))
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

/// What this device holds that a join must ask about before it goes ahead.
enum SyncJoinLocalData {
    /// Whether the store holds any record: one of every kind the journal syncs (doses, sessions,
    /// session notes, and any kind added to ``SyncStore/recordTypes``), or a My Meds item, a
    /// scheduled routine dose or a stock item. Only a device with none of them joins a camera-scanned
    /// code without a last question.
    static func hasRecords(in context: ModelContext) throws -> Bool {
        for type in SyncStore.recordTypes where try count(type, in: context) > 0 {
            return true
        }
        return try context.fetchCount(FetchDescriptor<DailyDoseItem>()) > 0
            || context.fetchCount(FetchDescriptor<RoutineOccurrence>()) > 0
            || context.fetchCount(FetchDescriptor<InventoryItem>()) > 0
    }

    private static func count<Record: SyncRecord>(_: Record.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<Record>())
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
            UserDefaults.standard.removeObject(forKey: SyncCoordinator.removedFromKey)
            SyncCoordinator.clearSameAccountWait()
            await SyncCoordinator.shared.restart()
        }
    }
}

/// Join with a Code, on the new device. A code, typed, scanned or from a link, only fills the
/// field: the exchange starts when the person taps Join. For a typed code both devices then show
/// the three words and the other's name, and nothing is installed, turned on or sent until the
/// person taps They Match here, whatever the other device does. A scanned code shows the same
/// words from the moment its reveal is posted until the other device's proof arrives, because
/// the other device shows words whenever the reveal it reads carries no proof. Once the proofs
/// check out there is nothing to compare: the join goes on to wait for the welcome, unless this
/// device already holds entries, which the person confirms first.
@Observable
final class SyncJoinModel {
    enum Phase: Hashable {
        case entering
        case connecting
        /// The person answers: the words to compare for a typed code, or only whose journal this
        /// is for a scanned one on a device that already holds entries.
        case confirming(SyncJoinConfirmation)
        /// Confirmed: waiting for the other device's welcome, then joining.
        case joining(SyncJoinConfirmation)
        case joined
        case declined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.entering
    private(set) var invalidCode = false
    /// The exchange with the other device. For a scanned code it outlives the words, which show
    /// while it waits for the other device's proof.
    private var task: Task<Void, Never>?
    /// Taking the welcome and installing it, after the person confirmed.
    private var joinTask: Task<Void, Never>?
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

    /// The person tapped Join: meets the other device at the code's slot. `scanned` is the invite
    /// a QR code or link filled the field with; its secret counts only while the field still holds
    /// its code. A scanned code joins without a last question only when this device's camera read
    /// it and the device holds no entries: a link could have come from anyone, so it always ends at
    /// the host's name.
    func join(_ text: String, scanned: SyncJoinInvite? = nil, hasEntries: Bool = false) {
        guard let code = SyncJoinCode(parsing: text) else {
            invalidCode = true
            return
        }
        let invite = SyncJoinInvite(code: code, secret: scanned?.code == code ? scanned?.secret : nil)
        let asksFirst = hasEntries || scanned?.source != .camera
        invalidCode = false
        phase = .connecting
        deadline = ContinuousClock.now + SyncJoinCode.lifetime
        task = Task(name: "Join with a code") { await exchange(invite, asksFirst: asksFirst) }
    }

    /// The person tapped They Match: takes the welcome, checks it against the words, and joins.
    func match() {
        guard case let .confirming(confirmation) = phase, let setup else { return }
        phase = .joining(confirmation)
        joinTask = Task(name: "Join the journal") { await accept(confirmation, setup: setup) }
    }

    /// The person tapped They Don't Match: nothing is installed, and a welcome that arrives is left unread.
    func decline() {
        cancel()
        phase = .declined
    }

    func cancel() {
        task?.cancel()
        joinTask?.cancel()
    }

    private func exchange(_ invite: SyncJoinInvite, asksFirst: Bool) async {
        guard let setup = await makeSetup() else { return phase = .stopped(.unavailable) }
        self.setup = setup
        do {
            let confirmation = try await SyncJoinExchange.guest(
                code: invite.code, machine: SyncJoinGuest(me: setup.me, secret: invite.secret),
                rendezvous: setup.link.rendezvous, until: deadline,
                showWords: { words in
                    if case .connecting = phase { phase = .confirming(words) }
                },
            )
            proved(confirmation, asksFirst: asksFirst)
        } catch {
            exchangeStopped(error)
        }
    }

    /// The exchange ended with `confirmation`. For a scanned code the words may be up already:
    /// the proof replaces them unless the person has answered them.
    private func proved(_ confirmation: SyncJoinConfirmation, asksFirst: Bool) {
        switch phase {
        case .connecting:
            break
        case let .confirming(shown) where !shown.scanned && shown.transcript == confirmation.transcript:
            break
        default:
            return
        }
        phase = .confirming(confirmation)
        if confirmation.scanned, !asksFirst {
            match()
        }
    }

    /// The exchange failed. Once the words are up, they decide: the old device spends the slot
    /// when its person answers them, which ends this side's wait for a proof. Only a proof that
    /// does not check out still ends the join, since the old device then saw other keys.
    private func exchangeStopped(_ error: any Error) {
        switch phase {
        case .connecting:
            stop(error)
        case .confirming, .joining:
            guard case SyncJoinFailure.proofMismatch = error else { return }
            joinTask?.cancel()
            phase = .declined
        case .entering, .joined, .declined, .stopped:
            return
        }
    }

    private func accept(_ confirmation: SyncJoinConfirmation, setup: SyncJoinSetup) async {
        do {
            let verified = try await welcome(for: confirmation, from: setup.link.inbox)
            try Task.checkCancellation()
            try await setup.install(verified)
            task?.cancel()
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
        case SyncJoinFailure.proofMismatch:
            phase = .declined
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
            if let signed = try await inbox.takeWelcome(for: confirmation) {
                return try signed.open(confirmation)
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw SyncJoinFailure.expired
    }
}
