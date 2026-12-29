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
    /// A request to the server got no answer: this device or the server is offline.
    case connection
    /// The welcome arrived but did not check out against the confirmed words.
    case notAdmitted
    /// The new device was removed from this journal before, and still has the identity it had
    /// then: it never heard it was removed, so it has not reset.
    case removedBefore(name: String)
    /// The copy this device sets aside before two journals merge could not be made, so nothing
    /// was merged.
    case noCopy
    /// This device holds entries and its Apple Account has a journal: whether the two merge is
    /// answered before a code is shown.
    case accountQuestion
    /// The code is for a device on another server. Nothing was sent anywhere.
    case otherServer(SyncServerChoice)

    /// What stopped the old device admitting the new one.
    static func admitting(_ error: any Error, guest: String) -> Self {
        if error is SyncJoinLocalData.CopyFailed { return .noCopy }
        return error as? SyncMembershipRecord.SignError == .deviceTaken ? .removedBefore(name: guest) : failure(error)
    }

    /// What stopped a join that `error` ended, past the problems each side names itself: a
    /// request that got no answer is the connection, and anything else the code.
    static func failure(_ error: any Error) -> Self {
        if let relay = error as? SyncRelayError, case .network = relay { return .connection }
        return .failed
    }
}

/// Whether `error` ended a join's task that was cancelled, by Close, by the sheet switching from
/// showing a code to taking one, or by the join moving on: nothing failed, and the phase is
/// already the one the cancel set. A request the cancel cuts off throws `URLError.cancelled`,
/// and the task is cancelled by then; the same error from a task nobody cancelled is a failure.
private func isCancellation(_ error: any Error) -> Bool {
    Task.isCancelled || error is CancellationError
}

/// The devices of the journal this device syncs, for Your Devices, with turning sync on and
/// off and the removal of a device. The first device to show the list founds the journal's record.
@Observable
final class SyncDevicesModel {
    static let shared = SyncDevicesModel()

    private(set) var devices: [SyncMembershipRecord.Member] = []
    private(set) var thisDevice: SyncDeviceID?
    /// ``devices`` without this one: who turning the switch off stops exchanging with.
    private(set) var otherDevices: [SyncMembershipRecord.Member] = []
    /// Display names for ``devices``, disambiguating identical device names as `"<name> (1)"`,
    /// `"<name> (2)"` in deterministic admission order.
    private(set) var deviceNames: [SyncDeviceID: String] = [:]
    /// Devices in ``devices`` whose display name collides with another device in the journal.
    private(set) var sharedDeviceNames: Set<SyncDeviceID> = []

    /// The label shown for `member` across Your Devices and its detail screen.
    func displayName(for member: SyncMembershipRecord.Member) -> String {
        deviceNames[member.device] ?? member.displayName
    }
    /// When each other device was last heard from (``SyncActivity``), as of the last ``load()``.
    private(set) var lastHeard: [SyncDeviceID: Date] = [:]
    /// When this device last finished a pass, as of the last ``load()``.
    private(set) var lastPass: Date?
    /// This device's membership record is there and cannot be read: sync is off until Remove This Device.
    private(set) var unreadable = false
    /// A restored journal's sync state cannot be reset: sync is off until Start Over on This Device.
    private(set) var restoreStuck = false
    /// Active devices of the account's journal besides this one: what turning the switch on joins.
    private(set) var accountDevices = 0
    /// A removal retired the journal's admission key and none is current, on a build that joins
    /// through the account: Your Devices offers Turn On Automatic Joining.
    private(set) var joiningPaused = false
    /// The account's devices join another journal than this device's, whose key is current:
    /// Your Devices says new devices join that one.
    private(set) var joiningMoved = false
    /// Whether a device/sync action (remove, turn off, reset, resume) is in flight.
    private(set) var isBusy = false
    /// Set when the last device/sync action failed; cleared on the next attempt or load.
    private(set) var actionFailed = false
    /// The account's journal this device would join, while sync waits for the person's answer:
    /// this device holds entries of its own, and joining merges them into that journal.
    private(set) var accountMerge: SyncAccountMerge?
    /// The merge of two journals this device has on record, with the day its undo ends
    /// (``SyncMergeUndo/availableUntil``) and the devices it merged with. Its "Before a Merge"
    /// copy is listed under Saved Copies whether or not the undo is on offer.
    private(set) var mergeUndo: SyncMergeUndo?
    /// Why ``mergeUndo`` cannot be undone on this device now: the merged journal has devices
    /// besides the two that merged. `nil` while it can be undone, or with no merge on record.
    private(set) var mergeUndoBlocked: SyncMergeUndo.Blocked?
    /// ``undoMerge()`` put the copy from before the merge in place: Piru must be relaunched to open it.
    private(set) var needsRestart = false
    /// ``confirmAccountMerge()`` stopped because the copy of this device's journal could not be made.
    private(set) var mergeCopyFailed = false
    /// ``confirmAccountMerge()`` ran without an error and the account's question still waits.
    private(set) var accountMergeStillAsks = false
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    /// What ``turnOn()`` led to.
    enum TurnOnOutcome {
        /// Another device action was in flight: nothing ran.
        case ignored
        case on
        /// The switch is on and sync waits for the answer to ``accountMerge``.
        case asksAboutMerge
    }

    /// What ``confirmAccountMerge()`` led to.
    enum AccountMergeOutcome {
        /// Another device action was in flight, or no question waits: nothing ran.
        case ignored
        case merged
        /// The merge failed (``actionFailed``, ``mergeCopyFailed``).
        case failed
        /// The merge ran and the question still waits (``accountMergeStillAsks``).
        case stillAsks
    }

    /// Whether turning the switch off asks first: this device exchanges its journal with
    /// another device or a person.
    var turnOffNeedsAsking: Bool {
        !otherDevices.isEmpty || !SyncPeopleModel.shared.wirePeople.isEmpty
    }

    /// The switch, on: starts sync here and lists this device as the journal's first. On a device
    /// that holds entries while the account has a journal, sync waits on ``accountMerge``.
    @discardableResult
    func turnOn() async -> TurnOnOutcome {
        guard !isBusy else { return .ignored }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        _ = await SyncCoordinator.shared.turnOn()
        await load()
        await SyncPeopleModel.shared.load()
        return accountMerge == nil ? .on : .asksAboutMerge
    }

    /// The person said to merge the two: sets a copy of this device's aside, joins the
    /// account's journal and merges into it.
    @discardableResult
    func confirmAccountMerge() async -> AccountMergeOutcome {
        guard !isBusy, accountMerge != nil else { return .ignored }
        isBusy = true
        actionFailed = false
        mergeCopyFailed = false
        accountMergeStillAsks = false
        defer { isBusy = false }
        do {
            try await SyncCoordinator.shared.answerAccountMerge(merging: true)
        } catch {
            actionFailed = true
            mergeCopyFailed = error is SyncJoinLocalData.CopyFailed
            log.error("Account's journal not merged: \(String(describing: error), privacy: .public)")
        }
        await load()
        if accountMerge == nil { SyncPeopleModel.shared.mergeAnswered() }
        await SyncPeopleModel.shared.load()
        if actionFailed { return .failed }
        guard accountMerge == nil else {
            accountMergeStillAsks = true
            return .stillAsks
        }
        return .merged
    }

    /// The person keeps the journals separate: this device syncs its own and nothing is merged.
    func declineAccountMerge() async {
        guard !isBusy, accountMerge != nil else { return }
        isBusy = true
        accountMergeStillAsks = false
        defer { isBusy = false }
        try? await SyncCoordinator.shared.answerAccountMerge(merging: false)
        await load()
        SyncPeopleModel.shared.mergeAnswered()
        await SyncPeopleModel.shared.load()
    }

    /// The switch, off: stops sync on this device. Its journal stays; its other devices keep theirs.
    func turnOff() async {
        guard !isBusy else { return }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        Defaults[.syncOffWithOtherDevices] = devices.count > 1
        Defaults[.syncEnabled] = false
        await SyncCoordinator.shared.applySwitch()
        await load()
        await SyncPeopleModel.shared.load()
    }

    /// The device that undid the merge on its side, while the person here has yet to answer:
    /// undo here too (``undoMerge()``), or keep the merged journal (``keepMerge()``).
    var mergeUndoneBy: String? {
        mergeUndo?.undoneBy
    }

    /// Undo This Merge: this device leaves the merged journal, telling its other devices, and
    /// its journal from before the merge is put back. The merged journal, with what was logged
    /// since, stays under Saved Copies. `true` when it is done and Piru must be relaunched
    /// (``needsRestart``).
    @discardableResult
    func undoMerge() async -> Bool {
        guard !isBusy, mergeUndo != nil else { return false }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        do {
            try await SyncCoordinator.shared.undoMerge()
            needsRestart = true
        } catch SyncCoordinator.MergeUndoError.blocked {
            // A device joined since the list was read: the load below says which.
            log.notice("Merge not undone: the journal has other devices")
        } catch {
            actionFailed = true
            log.error("Merge not undone: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncPeopleModel.shared.load()
        return needsRestart
    }

    /// Keep the merged journal after another device undid the merge on its side: its notice
    /// goes, and the merge can still be undone here while ``mergeUndo`` is on record.
    func keepMerge() {
        SyncMergeUndoStore.dismissNotice()
        mergeUndo = SyncMergeUndoStore.current()
        if mergeUndo == nil {
            mergeUndoBlocked = nil
        }
    }

    func loadAccount() async {
        accountDevices = await SyncCoordinator.shared.accountDeviceCount()
    }

    /// Reads the device list and the merge state again. Screens that show them reload every few
    /// seconds while open, so each field is set only when its value changed: an `@Observable`
    /// set notifies its readers even when the value is equal.
    func load() async {
        let coordinator = await SyncCoordinator.shared
        var unreadable = await coordinator.membershipUnreadable
        let restoreStuck = await coordinator.replacementStuck
        let accountMerge = await coordinator.accountMerge
        let mergeUndo = SyncMergeUndoStore.current()
        let mergeUndoBlocked = await coordinator.mergeUndoBlocked()
        // A list that cannot be read keeps the devices last read.
        var devices = self.devices
        var thisDevice = self.thisDevice
        var joiningPaused = self.joiningPaused
        var joiningMoved = self.joiningMoved
        if let context = await coordinator.joinContext {
            do {
                let record = try await coordinator.foundRecord(context, name: SyncDeviceInfo.name)
                let resolved = try record.resolve()
                devices = resolved.active
                thisDevice = context.identity.device
                joiningPaused = SyncCoordinator.joinsByAccount && SyncSameAccount.isAvailable && SyncSameAccount.isPaused(resolved)
                if resolved.admissionKeys.isEmpty {
                    joiningMoved = false
                } else {
                    joiningMoved = await coordinator.accountJoinsAnotherJournal(than: context.journal)
                }
            } catch {
                unreadable = error is SyncMembershipStore.Unreadable
                log.error("Device list unavailable: \(String(describing: error), privacy: .public)")
            }
        } else {
            devices = []
            thisDevice = nil
            joiningPaused = false
            joiningMoved = false
        }
        update(\.unreadable, to: unreadable)
        update(\.restoreStuck, to: restoreStuck)
        update(\.accountMerge, to: accountMerge)
        if accountMerge == nil {
            update(\.accountMergeStillAsks, to: false)
        }
        update(\.mergeUndo, to: mergeUndo)
        update(\.mergeUndoBlocked, to: mergeUndoBlocked)
        update(\.devices, to: devices)
        update(\.thisDevice, to: thisDevice)
        update(\.otherDevices, to: devices.filter { $0.device != thisDevice })
        update(\.deviceNames, to: SyncMembershipRecord.Member.disambiguatedNames(in: devices))
        update(\.sharedDeviceNames, to: SyncMembershipRecord.Member.sharedNameDeviceIDs(in: devices))
        update(\.joiningPaused, to: joiningPaused)
        update(\.joiningMoved, to: joiningMoved)
        update(\.lastHeard, to: SyncActivity.heard)
        update(\.lastPass, to: SyncActivity.lastPass)
    }

    /// Sets `property` only when `value` differs from it, so its readers redraw only on a change.
    private func update<Value: Equatable>(
        _ property: ReferenceWritableKeyPath<SyncDevicesModel, Value>, to value: Value,
    ) {
        if self[keyPath: property] != value {
            self[keyPath: property] = value
        }
    }

    /// How Connect with a Code opens on this device: on its own code when its journal has other
    /// devices or this device holds records, and whether it can switch to taking a code.
    func connectOpening(in modelContext: ModelContext) async -> SyncConnectOpening {
        await load()
        let canTake = devices.count <= 1
        // A store that cannot be counted is treated as holding a journal.
        let holdsJournal = (try? SyncJoinLocalData.hasRecords(in: modelContext)) ?? true
        return SyncConnectOpening(showsCode: !canTake || holdsJournal, canTakeCode: canTake)
    }

    /// Signs `device`'s removal into the record, which retires the journal's admission key and
    /// pauses automatic joining. From the next pass on, nothing is sealed to it but the removal
    /// that tells it it was removed.
    @discardableResult
    func remove(_ device: SyncDeviceID) async -> Bool {
        guard !isBusy, let context = await SyncCoordinator.shared.joinContext else { return false }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        do {
            try SyncSameAccount.remove(
                device, journal: context.journal, in: context.members, by: context.identity,
                now: HybridClock.millis(Date()),
            )
            await load()
            await SyncCoordinator.shared.pass()
            return true
        } catch {
            actionFailed = true
            log.error("Device not removed: \(String(describing: error), privacy: .public)")
            await load()
            return false
        }
    }

    /// Turn On Automatic Joining: a fresh admission key, signed here and left in iCloud Keychain,
    /// so the account's devices join with no code again.
    func resumeJoining() async {
        guard !isBusy, let context = await SyncCoordinator.shared.joinContext else { return }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        do {
            try SyncSameAccount.resumeJoining(
                journal: context.journal, in: context.members, by: context.identity, now: HybridClock.millis(Date()),
                replacingOtherJournal: true,
            )
        } catch {
            actionFailed = true
            log.error("Automatic joining not turned on: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncCoordinator.shared.pass()
    }

    /// Remove This Device: a fresh journal from this device's data, which the other devices join
    /// again. `true` when it was done.
    @discardableResult
    func reset() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        actionFailed = false
        defer { isBusy = false }
        var done = true
        do {
            try await SyncCoordinator.shared.resetSync(leavingAccount: true)
        } catch {
            done = false
            actionFailed = true
            log.error("Sync not reset: \(String(describing: error), privacy: .public)")
        }
        await load()
        await SyncPeopleModel.shared.load()
        return done
    }
}

/// How Connect with a Code opens (``SyncDevicesModel/connectOpening(in:)``).
struct SyncConnectOpening: Equatable {
    /// The sheet opens on this device's own code, and otherwise on taking the other device's.
    let showsCode: Bool
    /// The sheet can switch to taking the other device's code: this journal has no other devices.
    let canTakeCode: Bool
}

/// Connect with a Code, on the device that has the journal: turns sync on if it is off, shows a code and
/// its QR, waits for the new device, and asks to add it: after the words match for a typed code,
/// or at once for a scanned one whose proofs checked out. On Add it admits the device and sends
/// its welcome. A new device that holds entries of its own gets a second question first, since
/// adding it merges its journal into this one. When the two journals are two people's, either
/// device can end the join as a share between them (``shareInstead()``).
@Observable
final class SyncAddDeviceModel {
    enum Phase: Hashable {
        case starting
        case showing(SyncJoinInvite, expires: Date)
        case confirming(SyncJoinConfirmation)
        /// The words matched, or the scan proved itself, and the new device holds entries: the
        /// person says whether both journals are theirs, with both sides' holdings to read.
        case confirmingMerge(SyncJoinConfirmation)
        /// The person here said yes, and this device waits for the new device's person to say yes
        /// too (``SyncJoinConfirmation/guestConfirms``) before it admits the new device.
        case awaitingGuest(SyncJoinConfirmation)
        case adding
        case added(name: String)
        /// The new device's owner asks to share journals in place of joining: the person
        /// accepts, which pairs back, or declines.
        case asksToShare(name: String)
        /// This device asked the new device's owner to share journals in place of joining, and
        /// waits for their answer. No one is saved and no device admitted. The wait goes on
        /// with the sheet closed.
        case askedToShare(name: String)
        /// The join ended as a share: both owners agreed, the other owner is a paired person
        /// here, and no device was admitted.
        case sharedInstead(name: String)
        /// The other owner declined this device's "share instead", or the code ended with no
        /// answer: no one was saved, and no device was admitted.
        case shareDeclined(name: String)
        case declined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.starting
    /// The device in ``Phase/added(name:)`` brought entries of its own, and the merge of the two
    /// journals is on record.
    private(set) var mergedJournals = false
    /// This device's side of "share instead", once the exchange confirmed and both journals
    /// name an owner to pair with.
    private var sharing: SyncJoinShareFlow?
    /// The exchange with the new device, then the wait for its "share instead".
    private var exchange: Task<Void, Never>?
    private var context: SyncCoordinator.JoinContext?
    private var link: SyncJoinLink?
    private var code: SyncJoinCode?
    /// When the code shown ends.
    private var deadline = ContinuousClock.now
    /// What opens the new device's "confirmed" for the exchange on screen.
    private var confirmSeal: SyncJoinShareSeal?
    /// ``start()`` is under way, until it shows a code or stops.
    private var isStarting = false
    /// ``start()`` turned sync on to show a code. The switch goes back off when nothing comes
    /// of the sheet, so showing a code leaves it as the person set it.
    private var turnedSyncOn = false
    private let people: SyncJoinPeople
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    init(people: SyncJoinPeople = SyncJoinPeople()) {
        self.people = people
    }

    func start() async {
        guard case .starting = phase, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let running = await SyncCoordinator.shared.joinContext
        let started: SyncCoordinator.JoinContext?
        if let running {
            started = running
        } else {
            let wasOn = SyncCoordinator.isEnabled
            started = await SyncCoordinator.shared.turnOn()
            turnedSyncOn = !wasOn
        }
        guard let context = started, let link = SyncJoinLink.current(identity: context.identity) else {
            let asks = await SyncCoordinator.shared.accountMerge != nil
            return end(.stopped(asks ? .accountQuestion : .unavailable))
        }
        do {
            _ = try await SyncCoordinator.shared.foundRecord(context, name: SyncDeviceInfo.name)
        } catch {
            return end(.stopped(.unavailable))
        }
        // Closed while it started: no code is shown, so no exchange waits on one.
        guard case .starting = phase else { return restoreSwitch() }
        let invite = SyncJoinInvite.random()
        let me = SyncJoinParty(context.identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        let holdings = await SyncCoordinator.shared.joinHoldings()
        guard case .starting = phase else { return restoreSwitch() }
        // A join always says what each journal holds, so none starts before this device can count its own.
        guard let holdings else { return end(.stopped(.unavailable)) }
        self.context = context
        self.link = link
        code = invite.code
        phase = .showing(invite, expires: Date().addingTimeInterval(600))
        let deadline = ContinuousClock.now + SyncJoinCode.lifetime
        self.deadline = deadline
        exchange = Task(name: "Add a device") {
            do {
                let confirmation = try await SyncJoinExchange.host(
                    code: invite.code, secret: invite.secret, me: me, agreementKey: context.identity.agreementKey,
                    journal: context.journal, holdings: holdings, rendezvous: link.rendezvous, until: deadline,
                )
                confirmSeal = SyncJoinShareSeal(
                    confirmation, isHost: true, mine: context.identity.agreementKey,
                    secret: confirmation.scanned ? invite.secret : nil,
                )
                // A scan that proved itself has no words to compare, so a merge is the one question.
                watch(SyncJoinShare(
                    confirmation, isHost: true, agreementKey: context.identity.agreementKey, secret: invite.secret,
                    slot: invite.code.slot, rendezvous: link.rendezvous,
                ), until: deadline)
                phase = confirmation.scanned && confirmation.mergesJournals ? .confirmingMerge(confirmation) : .confirming(confirmation)
                await watchForShare()
            } catch let error where isCancellation(error) {
                return
            } catch SyncJoinFailure.expired {
                end(.stopped(.expired))
            } catch SyncJoinFailure.proofMismatch, SyncJoinFailure.sealMismatch {
                end(.declined)
            } catch {
                log.error("Join stopped: \(String(describing: error), privacy: .public)")
                end(.stopped(.failure(error)))
            }
        }
    }

    /// Ends the sheet's work in `phase`, with no device added and no share begun.
    private func end(_ phase: Phase) {
        self.phase = phase
        restoreSwitch()
    }

    /// Turns sync back off when ``start()`` turned it on and nothing came of the sheet. It
    /// stays on when turning it on joined the account's journal or asked about merging into
    /// it, which the Sync screen goes on from.
    private func restoreSwitch() {
        guard turnedSyncOn else { return }
        turnedSyncOn = false
        Task(name: "Sync off after Connect with a Code") {
            let devices = SyncDevicesModel.shared
            // Loaded either way: Your Devices shows the switch this sheet turned on.
            await devices.load()
            guard devices.accountMerge == nil, devices.devices.count <= 1 else { return }
            await devices.turnOff()
        }
    }

    /// "They Match", then the answer to the merge question when there is one: admits the new
    /// device and sends it the welcome. For a new device that holds entries the first call only
    /// moves on to ``Phase/confirmingMerge(_:)``; the call from there sets a copy of this
    /// device's journal aside and admits it. The admission is saved before the welcome goes out,
    /// so a device that installs a welcome is always in this device's record; a welcome that
    /// cannot be sent puts the record back as it was.
    func match() async {
        guard let context, let link, let code else { return }
        let confirmation: SyncJoinConfirmation
        switch phase {
        case let .confirming(asked) where asked.mergesJournals:
            sharing?.confirmWords()
            return phase = .confirmingMerge(asked)
        case let .confirming(asked), let .confirmingMerge(asked):
            confirmation = asked
        default:
            return
        }
        guard !isSharing else { return }
        exchange?.cancel()
        if confirmation.guestConfirms {
            phase = .awaitingGuest(confirmation)
            guard await guestConfirmed(confirmation, slot: code.slot, rendezvous: link.rendezvous) else { return }
        }
        phase = .adding
        // The new device's owner may have asked to share while this question was on screen:
        // one more read, so a device whose owner asked for a share is not admitted.
        if let sharing, await sharing.theirRequestArrived() {
            return phase = .asksToShare(name: sharing.share.name)
        }
        do {
            if confirmation.mergesJournals {
                try await SyncCoordinator.shared.setAsideBeforeMerge()
                // Setting the copy aside took a while: the same read once more, before the
                // new device is admitted.
                if let sharing, await sharing.theirRequestArrived() {
                    await SyncCoordinator.shared.discardMergeCopy()
                    return phase = .asksToShare(name: sharing.share.name)
                }
            }
            guard let held = try context.members.record(for: context.journal) else { throw SyncJoinProblem.unavailable }
            var record = held
            let welcome = try SyncJoinAdmission.admit(
                confirmation, into: &record, identity: context.identity, now: HybridClock.millis(Date()),
            )
            try await SyncJoinAdmission.delivering {
                try context.members.save(record)
                do {
                    try await link.delivery.deliver(welcome, to: confirmation.guest)
                } catch {
                    // The new device never got its welcome, so the record goes back to before its
                    // admission, unless a pass merged another device's statements into it meanwhile.
                    if (try? context.members.record(for: context.journal)) == record {
                        do {
                            try context.members.save(held)
                        } catch let restore {
                            log.error("Admission not taken back: \(String(describing: restore), privacy: .public)")
                        }
                    }
                    throw error
                }
            }
            SyncSameAccount.refresh(record)
            if confirmation.mergesJournals {
                await SyncCoordinator.shared.recordMerge(
                    journal: context.journal, with: [confirmation.guest.name], ids: [confirmation.guest.device],
                )
            }
            try? await link.rendezvous.spend(code.slot)
            turnedSyncOn = false
            mergedJournals = confirmation.mergesJournals && SyncMergeUndoStore.current() != nil
            phase = .added(name: confirmation.guest.name)
            await SyncDevicesModel.shared.load()
            await SyncCoordinator.shared.pass()
        } catch {
            log.error("Device not added: \(String(describing: error), privacy: .public)")
            await SyncCoordinator.shared.discardMergeCopy()
            try? await link.rendezvous.spend(code.slot)
            end(.stopped(.admitting(error, guest: confirmation.guest.name)))
            await SyncDevicesModel.shared.load()
        }
    }

    /// Waits in ``Phase/awaitingGuest(_:)`` for the new device's person to say yes too. `true`
    /// once they did; otherwise the join has ended, in the phase that says how: Cancel, the new
    /// device's "share instead", its no (which spends the code), the code ending, or no connection.
    private func guestConfirmed(
        _ confirmation: SyncJoinConfirmation, slot: String, rendezvous: any SyncJoinRendezvous,
    ) async -> Bool {
        guard let confirmSeal else {
            end(.stopped(.failed))
            try? await rendezvous.spend(slot)
            return false
        }
        let answer: SyncJoinGuestAnswer
        do {
            answer = try await SyncJoinExchange.awaitConfirmation(
                confirmSeal, from: confirmation.guest, slot: slot, rendezvous: rendezvous, until: deadline,
            )
        } catch {
            // Closed meanwhile: cancel() set the phase and spent the code.
            guard case .awaitingGuest = phase else { return false }
            switch error {
            case SyncJoinFailure.expired:
                end(.stopped(.expired))
            case _ where SyncJoinProblem.failure(error) == .connection:
                end(.stopped(.connection))
            default:
                // The slot ended under the wait: the new device's person said no, or it stopped.
                end(.declined)
            }
            try? await rendezvous.spend(slot)
            return false
        }
        guard case .awaitingGuest = phase else { return false }
        switch answer {
        case .confirmed:
            return true
        case .sharesInstead:
            // The request is still in the slot: this read hands it to the share's flow.
            if let sharing, await sharing.theirRequestArrived(), case .awaitingGuest = phase {
                phase = .asksToShare(name: sharing.share.name)
            } else if case .awaitingGuest = phase {
                end(.declined)
                try? await rendezvous.spend(slot)
            }
            return false
        }
    }

    /// "They Don't Match": spends the code, so whoever is on the other end gets nothing.
    func decline() async {
        switch phase {
        case .showing, .confirming, .confirmingMerge: break
        default: return
        }
        // A "share instead" on its way out ends the join by itself.
        guard !isSharing else { return }
        exchange?.cancel()
        end(.declined)
        if let link, let code {
            try? await link.rendezvous.spend(code.slot)
        }
    }

    /// Cancel, or the sheet closing: ends the exchange and spends the code unless it is done.
    /// With the new device's "share instead" unanswered, it declines it. A device being added,
    /// an answer on its way out and this device's own "share instead" all go on to their end.
    func cancel() {
        switch phase {
        // After "share instead" the slot stays open for the new device to read it.
        case .adding, .added, .askedToShare, .sharedInstead, .shareDeclined, .declined, .stopped:
            return
        case .asksToShare:
            guard !isSharing else { return }
            exchange?.cancel()
            // The slot stays open for the new device to read the answer.
            end(.declined)
            guard let sharing else { return }
            Task(name: "Decline sharing instead") { await sharing.decline() }
            return
        default:
            break
        }
        // What "share instead" sent stays for the new device to read; `took` ends the join.
        guard !isSharing else { return }
        exchange?.cancel()
        end(.declined)
        guard let link, let code else { return }
        Task(name: "Spend a join code") { try? await link.rendezvous.spend(code.slot) }
    }

    /// The other journal's owner, while the question on screen can end as a share between two
    /// people in place of a join.
    var shareInsteadName: String? {
        switch phase {
        case .confirming, .confirmingMerge: sharing?.share.name
        default: nil
        }
    }

    /// "Share instead" is on its way to the new device, or its owner is being saved.
    var isSharing: Bool {
        sharing?.isPairing ?? false
    }

    /// The exchange whose check words the person compares before this device pairs with the
    /// other owner, while a share is on offer or asked for. The screen shows the words and
    /// calls ``confirmWords()`` when the person goes on from them. `nil` once the code was
    /// scanned or the words confirmed.
    var shareWordsToConfirm: SyncJoinConfirmation? {
        switch phase {
        case .confirming, .confirmingMerge, .asksToShare: sharing?.wordsToConfirm
        default: nil
        }
    }

    /// What the person answers before the other owner is saved (``answerShare(_:)``): they
    /// look like someone already paired on this device.
    var shareQuestion: SyncJoinShareQuestion? {
        sharing?.question
    }

    /// The person compared the check words on this device's screen and went on from it.
    func confirmWords() {
        sharing?.confirmWords()
    }

    /// "Share with <name> Instead": asks the new device's owner, and ends the join with no
    /// device admitted. Its owner is saved as a paired person once they accept
    /// (``Phase/sharedInstead(name:)``). Does nothing until the code was scanned or the person
    /// confirmed the words, and waits on ``shareQuestion`` when it asks one.
    func shareInstead() async {
        guard let sharing, shareInsteadName != nil else { return }
        await took(sharing.pair())
    }

    /// The answer to ``Phase/asksToShare(name:)``: pairs back with the new device's owner and
    /// tells it so, under the conditions of ``shareInstead()``.
    func acceptShare() async {
        guard case .asksToShare = phase, let sharing else { return }
        await took(sharing.pair())
    }

    /// The answer to ``shareQuestion``. Stopping declines the new device's "share instead" when
    /// it asked, and otherwise leaves the join where it was.
    func answerShare(_ response: SyncJoinShareResponse) async {
        switch phase {
        case .confirming, .confirmingMerge, .asksToShare: break
        default: return
        }
        guard let sharing, sharing.question != nil else { return }
        await took(sharing.pair(answering: response))
    }

    /// Declines ``Phase/asksToShare(name:)``: nothing is saved, and the new device is told.
    func declineShare() async {
        guard case .asksToShare = phase, let sharing, !isSharing else { return }
        exchange?.cancel()
        end(.declined)
        await sharing.decline()
    }

    private func took(_ step: SyncJoinShareFlow.Step) async {
        switch step {
        case .refused, .asks:
            break
        case let .asked(name):
            // The slot stays open: the new device reads the question, and this one its answer.
            exchange?.cancel()
            phase = .askedToShare(name: name)
            // Held until the answer: with the sheet closed meanwhile, a no still turns back
            // off the switch this sheet turned on.
            sharing?.answered = { outcome in self.answered(outcome) }
        case let .paired(name):
            // The slot stays open for the new device to read the answer.
            exchange?.cancel()
            turnedSyncOn = false
            phase = .sharedInstead(name: name)
        case .declined:
            exchange?.cancel()
            end(.declined)
        case .failed:
            exchange?.cancel()
            end(.stopped(.failed))
            if let link, let code {
                try? await link.rendezvous.spend(code.slot)
            }
        }
    }

    /// Keeps this device's side of "share instead" for an exchange that can end as one.
    private func watch(_ share: SyncJoinShare?, until deadline: ContinuousClock.Instant) {
        guard let share else { return }
        let flow = SyncJoinShareFlow(share, people: people, until: deadline)
        flow.answered = { [weak self] outcome in self?.answered(outcome) }
        sharing = flow
    }

    /// This device's "share instead" ended, with the sheet open or closed.
    private func answered(_ outcome: SyncJoinShareFlow.Outcome) {
        sharing?.answered = nil
        guard case let .askedToShare(asked) = phase else { return }
        switch outcome {
        case let .accepted(name):
            turnedSyncOn = false
            phase = .sharedInstead(name: name)
        case .declined: end(.shareDeclined(name: asked))
        case .failed: end(.stopped(.failed))
        }
    }

    /// Waits for the new device's "share instead" while this device still asks its question.
    private func watchForShare() async {
        guard let sharing, await sharing.theirRequest() else { return }
        switch phase {
        case .confirming, .confirmingMerge: phase = .asksToShare(name: sharing.share.name)
        default: break
        }
    }
}

/// What this device holds that a join must ask about before it goes ahead.
nonisolated enum SyncJoinLocalData {
    /// The copy a merge sets aside first could not be made.
    struct CopyFailed: Error {}

    /// The owner's name as a join sends it: empty while it is still the name every install
    /// starts with, which says nothing about whose journal this is.
    @MainActor static var ownerName: String {
        let name = ProfileDirectory.shared.owner.name
        return name == ProfileRegistry.defaultOwnerName ? "" : name
    }

    /// The owner profile's sharing identity as a join sends it, minted the first time it is
    /// asked for. `nil` when the Keychain gives none or the owner's name cleans to nothing.
    @MainActor static var ownerSharing: SyncJoinSharing? {
        let owner = ProfileDirectory.shared.owner
        guard let identity = try? ShareIdentityStore.shared.identity(for: owner.id) else { return nil }
        let sharing = SyncJoinSharing(PairingCode(identity: identity, profile: owner))
        return sharing.pairingCode == nil ? nil : sharing
    }

    /// What the store holds, as the other device's merge question shows it.
    static func holdings(
        in context: ModelContext, owner: String, sharing: SyncJoinSharing? = nil,
    ) throws -> SyncJoinHoldings {
        try SyncJoinHoldings(
            owner: owner, entries: count(DoseEntry.self, in: context), sessions: count(Session.self, in: context),
            medications: count(DailyDoseItem.self, in: context), hasRecords: hasRecords(in: context), sharing: sharing,
        )
    }

    /// Whether the store holds any synced record (`SyncStore.recordTypes`). Only a device with none
    /// joins a camera-scanned code without a last confirmation question.
    static func hasRecords(in context: ModelContext) throws -> Bool {
        // The settings singletons exist on every device that has launched once, and a join takes
        // the journal's values for them: they are no entries to ask about.
        let entries = SyncStore.recordTypes.filter { $0 != UserProfileRecord.self && $0 != NotificationPreferences.self }
        for type in entries where try count(type, in: context) > 0 {
            return true
        }
        return false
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
    /// The private half of `me`'s agreement key, which opens the other device's sealed holdings.
    let agreementKey: Curve25519.KeyAgreement.PrivateKey
    /// What this device's journal holds, sent sealed to the other device.
    let holdings: SyncJoinHoldings
    /// Saves the joined journal's record and sync state, turns sync on and starts it. The
    /// confirmation is the exchange the welcome answered.
    let install: (VerifiedSyncJoinWelcome, SyncJoinConfirmation) async throws -> Void
    /// The people paired on this device, for a join that ends as a share.
    var people = SyncJoinPeople()

    /// This device's setup, with sync off or on. Turns nothing on. `nil` while this device
    /// cannot count what its journal holds, which every join sends.
    static func current() async -> Self? {
        guard let (identity, stateDirectory) = try? await SyncCoordinator.shared.joinSetup(),
              let link = SyncJoinLink.current(identity: identity),
              let holdings = await SyncCoordinator.shared.joinHoldings()
        else { return nil }
        let me = SyncJoinParty(identity, name: SyncDeviceInfo.name, platform: SyncDeviceInfo.platform)
        return Self(link: link, me: me, agreementKey: identity.agreementKey, holdings: holdings) { verified, confirmation in
            // A device that holds records keeps a copy of them from before the merge, or does not merge.
            try await SyncCoordinator.shared.setAsideBeforeMerge()
            let members = SyncMembershipStore(stateDirectory: stateDirectory)
            // If this device was solo in its own journal and is joining another, free the
            // iCloud Keychain slot so the joined journal can occupy it.
            if let prior = SyncCoordinator.namedJournal(in: members), prior != verified.welcome.record.journal,
               let oldRecord = try? members.record(for: prior),
               let resolved = try? oldRecord.resolve(),
               resolved.active.count <= 1 {
                SyncSameAccount.forget(prior)
            }
            // A record this device founded under the joined journal's id is replaced by the
            // install: the account's item that names that founding goes with it, and sync stops
            // first, so a pass in flight writes nothing of it back.
            let joined = verified.welcome.record
            if let held = try? members.record(for: joined.journal), held.anchor != joined.anchor {
                SyncSameAccount.forget(joined.journal, founding: held.anchor)
            }
            await SyncCoordinator.shared.stop()
            do {
                try members.install(verified, device: identity.device, stateDirectory: stateDirectory)
            } catch {
                await SyncCoordinator.shared.discardMergeCopy()
                throw error
            }
            // On record before sync restarts and merges: an undo the other device sends at once
            // finds the merge it undoes. A journal that held nothing is no merge to undo.
            if confirmation.hostHoldings.hasRecords {
                await SyncCoordinator.shared.recordMerge(
                    journal: confirmation.journal, with: [confirmation.host.name], ids: [confirmation.host.device],
                )
            } else {
                await SyncCoordinator.shared.discardMergeCopy()
            }
            Defaults[.syncEnabled] = true
            SyncCoordinator.clearRemoval()
            SyncCoordinator.clearSameAccountWait()
            await SyncCoordinator.shared.restart()
        }
    }
}

/// Connect with a Code, on the new device. A code typed, pasted, read from a photo or opened as a
/// link only fills the field: the exchange starts when the person taps Join. A code the camera
/// reads starts it at once. For a typed code both devices then show
/// the three words and the other's name, and nothing is installed, turned on or sent until the
/// person taps They Match here, whatever the other device does. A scanned code either proves
/// itself on both devices or stops the join. Once the proofs check out there is nothing to
/// compare: the join goes on to wait for the welcome, unless this device already holds entries,
/// which the person confirms first (``Phase/confirmingMerge(_:)``): joining merges them into the
/// other device's journal. When the two journals are two people's, either device can end the join
/// as a share between them (``shareInstead()``).
@Observable
final class SyncJoinModel {
    enum Phase: Hashable {
        case entering
        case connecting
        /// The person answers: the words to compare for a typed code, or only whose journal this
        /// is for a scanned one that came from a link.
        case confirming(SyncJoinConfirmation)
        /// This device holds entries, and the words matched or the scan proved itself: the person
        /// says whether both journals are theirs, with both sides' holdings to read.
        case confirmingMerge(SyncJoinConfirmation)
        /// Confirmed: waiting for the other device's welcome, then joining.
        case joining(SyncJoinConfirmation)
        case joined
        /// The other device's owner asks to share journals in place of this device joining: the
        /// person accepts, which pairs back, or declines.
        case asksToShare(name: String)
        /// This device asked the other device's owner to share journals in place of joining,
        /// and waits for their answer. No one is saved and nothing installed. The wait goes on
        /// with the sheet closed.
        case askedToShare(name: String)
        /// The join ended as a share: both owners agreed, the other owner is a paired person
        /// here, and nothing was installed.
        case sharedInstead(name: String)
        /// The other owner declined this device's "share instead", or the code ended with no
        /// answer: no one was saved, and nothing was installed.
        case shareDeclined(name: String)
        case declined
        case stopped(SyncJoinProblem)
    }

    private(set) var phase = Phase.entering
    private(set) var invalidCode = false
    /// The join in ``Phase/joined`` merged this device's entries into the other device's
    /// journal, and the merge is on record.
    private(set) var mergedJournals = false
    /// This device's side of "share instead", once the exchange confirmed and both journals
    /// name an owner to pair with.
    private var sharing: SyncJoinShareFlow?
    /// The welcome is being installed, which nothing interrupts.
    private var installing = false
    /// This device's yes is on its way to the old device, or there.
    private var confirmSent = false
    /// The exchange with the other device, which ends with the confirmation to show, then the
    /// wait for its "share instead".
    private var task: Task<Void, Never>?
    /// Taking the welcome and installing it, after the person confirmed.
    private var joinTask: Task<Void, Never>?
    private var deadline = ContinuousClock.now
    private var setup: SyncJoinSetup?
    private var activeCode: SyncJoinCode?
    /// What seals this device's "confirmed" for the exchange on screen.
    private var confirmSeal: SyncJoinShareSeal?
    /// This device holds entries, by the caller's count or its own holdings: joining merges them.
    private var merges = false
    private let makeSetup: () async -> SyncJoinSetup?
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    init(setup: @escaping () async -> SyncJoinSetup? = { await SyncJoinSetup.current() }) {
        makeSetup = setup
    }

    var isWorking: Bool {
        switch phase {
        case .connecting, .joining: true
        default: isSharing
        }
    }

    /// Resets back to the code-entry screen so the user can retry after a failure or decline.
    func resetForRetry() {
        cancel()
        activeCode = nil
        invalidCode = false
        phase = .entering
    }

    /// The person tapped Join: meets the other device at the code's slot. `scanned` is the invite
    /// a QR code or link filled the field with; its secret counts only while the field still holds
    /// its code. Pasting a full `piru://sync-join?...#k=...` URL into the text field preserves its
    /// secret too (always asking first, since only an in-app camera scan on an empty device skips
    /// the final confirmation).
    func join(_ text: String, scanned: SyncJoinInvite? = nil, hasEntries: Bool = false) {
        guard !installing else { return }
        let parsedInvite = SyncJoinInvite(parsing: text)
        guard let code = parsedInvite?.code ?? SyncJoinCode(parsing: text) else {
            invalidCode = true
            return
        }
        task?.cancel()
        joinTask?.cancel()
        let read = scanned?.code == code ? scanned : parsedInvite
        // A code for a device on another server stops here, before any request: a link never
        // sends this device to a server, and the two devices would not meet on this one.
        guard let mine = SyncServerChoice.inUse else {
            activeCode = nil
            phase = .stopped(.unavailable)
            return
        }
        if let theirs = read?.server, theirs != mine {
            activeCode = nil
            phase = .stopped(.otherServer(theirs))
            return
        }
        let secret = read?.secret
        let invite = SyncJoinInvite(code: code, secret: secret)
        let asksFirst = scanned?.source != .camera
        activeCode = code
        invalidCode = false
        merges = hasEntries
        sharing = nil
        confirmSeal = nil
        phase = .connecting
        deadline = ContinuousClock.now + SyncJoinCode.lifetime
        task = Task(name: "Join with a code") { await exchange(invite, asksFirst: asksFirst) }
    }

    /// ``join(_:scanned:hasEntries:)`` with what `modelContext` holds: a store that holds
    /// records, or cannot be counted, merges into the other journal, so the join asks first.
    func join(_ text: String, scanned: SyncJoinInvite?, countingIn modelContext: ModelContext) {
        let hasEntries = (try? SyncJoinLocalData.hasRecords(in: modelContext)) ?? true
        join(text, scanned: scanned, hasEntries: hasEntries)
    }

    /// The person tapped They Match, then answered the merge question when this device holds
    /// entries: takes the welcome, checks it against the words, and joins. On a device that holds
    /// entries the first call only moves on to ``Phase/confirmingMerge(_:)``.
    func match() {
        guard let setup else { return }
        let confirmation: SyncJoinConfirmation
        switch phase {
        case let .confirming(asked) where merges:
            sharing?.confirmWords()
            return phase = .confirmingMerge(asked)
        case let .confirming(asked), let .confirmingMerge(asked):
            confirmation = asked
        default:
            return
        }
        guard !isSharing else { return }
        sharing?.confirmWords()
        phase = .joining(confirmation)
        joinTask = Task(name: "Join the journal") { await accept(confirmation, setup: setup) }
    }

    /// The person tapped They Don't Match: spends the code, nothing is installed, and a welcome
    /// that arrives is left unread.
    func decline() {
        switch phase {
        case .confirming, .confirmingMerge, .joining: break
        default: return
        }
        guard !installing, !confirmSent, !isSharing else { return }
        spendActiveSlot()
        cancel()
        phase = .declined
    }

    /// Cancel, or the sheet closing: ends the join and spends the code unless it is done. With
    /// the other device's "share instead" unanswered, it declines it. A welcome being installed,
    /// an answer on its way out, this device's yes once it is sent, and this device's own "share
    /// instead" all go on to their end.
    func cancel() {
        guard !installing, !confirmSent, !isSharing else { return }
        if case .asksToShare = phase, let sharing {
            // The slot stays open for the other device to read the answer.
            activeCode = nil
            phase = .declined
            Task(name: "Decline sharing instead") { await sharing.decline() }
        }
        spendActiveSlot()
        task?.cancel()
        joinTask?.cancel()
    }

    private func spendActiveSlot() {
        switch phase {
        case .joined, .askedToShare, .sharedInstead, .shareDeclined, .declined, .stopped: return
        default: break
        }
        guard let rendezvous = setup?.link.rendezvous, let slot = activeCode?.slot else { return }
        activeCode = nil
        Task(name: "Spend guest join slot") { try? await rendezvous.spend(slot) }
    }

    private func exchange(_ invite: SyncJoinInvite, asksFirst: Bool) async {
        let made = await makeSetup()
        // Cancelled while the setup was made: no commit has gone out, so no slot is open, and
        // none may open after the person left the join.
        guard !Task.isCancelled else { return }
        guard let setup = made else { return phase = .stopped(.unavailable) }
        self.setup = setup
        merges = merges || setup.holdings.hasRecords
        let machine = SyncJoinGuest(
            me: setup.me, agreementKey: setup.agreementKey, holdings: setup.holdings, secret: invite.secret,
        )
        do {
            let confirmation = try await SyncJoinExchange.guest(
                code: invite.code, machine: machine, rendezvous: setup.link.rendezvous, until: deadline,
            )
            confirmSeal = SyncJoinShareSeal(
                confirmation, isHost: false, mine: setup.agreementKey, secret: confirmation.scanned ? invite.secret : nil,
            )
            watch(SyncJoinShare(
                confirmation, isHost: false, agreementKey: setup.agreementKey, secret: invite.secret,
                slot: invite.code.slot, rendezvous: setup.link.rendezvous,
            ), people: setup.people)
            exchanged(confirmation, asksFirst: asksFirst)
        } catch {
            guard case .connecting = phase else { return }
            return stop(error)
        }
        await watchForShare()
    }

    /// The exchange ended with `confirmation`, while this join still waits on it.
    private func exchanged(_ confirmation: SyncJoinConfirmation, asksFirst: Bool) {
        guard case .connecting = phase else { return }
        guard confirmation.scanned else { return phase = .confirming(confirmation) }
        // A scan that proved itself leaves no words to compare: the merge is the one question
        // on a device that holds entries, and an empty device that read the code with its own
        // camera has none.
        if merges {
            phase = .confirmingMerge(confirmation)
        } else {
            phase = .confirming(confirmation)
            if !asksFirst { match() }
        }
    }

    private func accept(_ confirmation: SyncJoinConfirmation, setup: SyncJoinSetup) async {
        do {
            if confirmation.guestConfirms {
                guard let confirmSeal, let slot = activeCode?.slot else { throw SyncJoinFailure.malformed }
                // The old device admits this one once it reads the yes, so from here on the join
                // goes to its end: Close leaves it running, as it does an install.
                confirmSent = true
                do {
                    try await SyncJoinExchange.confirm(confirmSeal, slot: slot, rendezvous: setup.link.rendezvous)
                } catch SyncRelayError.refused(status: 409) {
                    // The old device ended the join before this yes reached it.
                    guard case .joining = phase else { return }
                    activeCode = nil
                    return phase = .declined
                } catch {
                    // A post whose answer was lost may have arrived, and one is never repeated:
                    // the slot says whether the old device can read it.
                    let arrived = try? await SyncJoinExchange.holdsOwnConfirmation(
                        from: confirmation.guest, slot: slot, rendezvous: setup.link.rendezvous,
                    )
                    guard arrived == true else {
                        confirmSent = false
                        throw error
                    }
                }
            }
            let verified = try await welcome(for: confirmation, from: setup.link.inbox)
            try Task.checkCancellation()
            installing = true
            defer { installing = false }
            let installed = Date()
            try await setup.install(verified, confirmation)
            // A merge on record from this install on is this join's.
            mergedJournals = SyncMergeUndoStore.current().map { $0.mergedAt >= installed } ?? false
            phase = .joined
            task?.cancel()
            await SyncDevicesModel.shared.load()
        } catch {
            stop(error)
        }
    }

    /// The other journal's owner, while the question on screen can end as a share between two
    /// people in place of a join.
    var shareInsteadName: String? {
        switch phase {
        case .confirming, .confirmingMerge: sharing?.share.name
        default: nil
        }
    }

    /// "Share instead" is on its way to the other device, or its owner is being saved.
    var isSharing: Bool {
        sharing?.isPairing ?? false
    }

    /// The exchange whose check words the person compares before this device pairs with the
    /// other owner, while a share is on offer or asked for. The screen shows the words and
    /// calls ``confirmWords()`` when the person goes on from them. `nil` once the code was
    /// scanned or the words confirmed.
    var shareWordsToConfirm: SyncJoinConfirmation? {
        switch phase {
        case .confirming, .confirmingMerge, .asksToShare: sharing?.wordsToConfirm
        default: nil
        }
    }

    /// What the person answers before the other owner is saved (``answerShare(_:)``): they
    /// look like someone already paired on this device.
    var shareQuestion: SyncJoinShareQuestion? {
        sharing?.question
    }

    /// The person compared the check words on this device's screen and went on from it.
    func confirmWords() {
        sharing?.confirmWords()
    }

    /// "Share with <name> Instead": asks the other device's owner, and ends the join with
    /// nothing installed. Its owner is saved as a paired person once they accept
    /// (``Phase/sharedInstead(name:)``). Does nothing until the code was scanned or the person
    /// confirmed the words, and waits on ``shareQuestion`` when it asks one.
    func shareInstead() async {
        guard let sharing, shareInsteadName != nil else { return }
        await took(sharing.pair())
    }

    /// The answer to ``Phase/asksToShare(name:)``: pairs back with the other device's owner and
    /// tells it so, under the conditions of ``shareInstead()``.
    func acceptShare() async {
        guard case .asksToShare = phase, let sharing else { return }
        await took(sharing.pair())
    }

    /// The answer to ``shareQuestion``. Stopping declines the other device's "share instead"
    /// when it asked, and otherwise leaves the join where it was.
    func answerShare(_ response: SyncJoinShareResponse) async {
        switch phase {
        case .confirming, .confirmingMerge, .asksToShare: break
        default: return
        }
        guard let sharing, sharing.question != nil else { return }
        await took(sharing.pair(answering: response))
    }

    /// Declines ``Phase/asksToShare(name:)``: nothing is saved, and the other device is told.
    func declineShare() async {
        guard case .asksToShare = phase, let sharing, !isSharing else { return }
        endWithSlotOpen(.declined)
        await sharing.decline()
    }

    private func took(_ step: SyncJoinShareFlow.Step) {
        switch step {
        case .refused, .asks:
            break
        case let .asked(name):
            endWithSlotOpen(.askedToShare(name: name))
        case let .paired(name):
            endWithSlotOpen(.sharedInstead(name: name))
        case .declined:
            endWithSlotOpen(.declined)
        case .failed:
            spendActiveSlot()
            task?.cancel()
            joinTask?.cancel()
            phase = .stopped(.failed)
        }
    }

    /// Ends the join in `phase` and leaves the code unspent: the other device still reads what
    /// this one sent.
    private func endWithSlotOpen(_ phase: Phase) {
        activeCode = nil
        task?.cancel()
        joinTask?.cancel()
        self.phase = phase
    }

    /// Keeps this device's side of "share instead" for an exchange that can end as one.
    private func watch(_ share: SyncJoinShare?, people: SyncJoinPeople) {
        guard let share else { return }
        let flow = SyncJoinShareFlow(share, people: people, until: deadline)
        flow.answered = { [weak self] outcome in self?.answered(outcome) }
        sharing = flow
    }

    /// This device's "share instead" ended, with the sheet open or closed.
    private func answered(_ outcome: SyncJoinShareFlow.Outcome) {
        guard case let .askedToShare(asked) = phase else { return }
        switch outcome {
        case let .accepted(name): phase = .sharedInstead(name: name)
        case .declined: phase = .shareDeclined(name: asked)
        case .failed: phase = .stopped(.failed)
        }
    }

    /// Waits for the other device's "share instead" while this join still asks or waits for the
    /// welcome. One that arrives once the welcome is being installed changes nothing.
    private func watchForShare() async {
        guard let sharing, await sharing.theirRequest() else { return }
        switch phase {
        case .confirming, .confirmingMerge:
            break
        case .joining where !installing:
            joinTask?.cancel()
        default:
            return
        }
        phase = .asksToShare(name: sharing.share.name)
    }

    private func stop(_ error: any Error) {
        guard !isCancellation(error) else { return }
        // Nothing more is read from the slot, whatever stopped the join.
        spendActiveSlot()
        switch error {
        case SyncJoinFailure.expired, SyncRelayError.refused(status: 409):
            phase = .stopped(.expired)
        case SyncJoinFailure.proofMismatch, SyncJoinFailure.sealMismatch:
            phase = .declined
        case is SignedSyncJoinWelcome.OpenError:
            phase = .stopped(.notAdmitted)
        case is SyncJoinLocalData.CopyFailed:
            phase = .stopped(.noCopy)
        default:
            log.error("Join stopped: \(String(describing: error), privacy: .public)")
            phase = .stopped(.failure(error))
        }
    }

    /// Waits for the other device's welcome and checks it against the words both showed. Uses
    /// long-polling when supported and retries transient network/relay errors until `deadline`.
    private func welcome(
        for confirmation: SyncJoinConfirmation, from inbox: any SyncJoinWelcomeInbox,
    ) async throws -> VerifiedSyncJoinWelcome {
        var failures = 0
        while ContinuousClock.now < deadline {
            let left = ContinuousClock.now.duration(to: deadline)
            let wait = min(25, max(1, Int(left.components.seconds)))
            do {
                if let signed = try await inbox.takeWelcome(for: confirmation, wait: wait) {
                    return try signed.open(confirmation)
                }
                failures = 0
                try await Task.sleep(for: .milliseconds(250))
            } catch let error as SyncRelayError where error.isTransient {
                failures += 1
                let backoff = SyncRelayTransport.listenerBackoff(failures: failures, after: error)
                let sleepFor = min(backoff, ContinuousClock.now.duration(to: deadline))
                if sleepFor > .zero { try await Task.sleep(for: sleepFor) }
            }
        }
        throw SyncJoinFailure.expired
    }
}
