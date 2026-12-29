import Foundation
import os
import SwiftData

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
