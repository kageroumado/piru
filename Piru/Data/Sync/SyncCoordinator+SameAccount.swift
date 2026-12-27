import Foundation
import os

/// Joining on one Apple Account (``SyncSameAccount``): a device that turns sync on with no journal
/// of its own joins the account's journal with its admission key, and the device that founds a
/// journal leaves the key for the others. A device that holds entries joins only once the person
/// says to merge the two (``SyncCoordinator/accountMerge``); told to keep them separate, it
/// founds its own journal, which becomes the account's.
///
/// While a device that joined this way waits for a welcome or its first catch-up,
/// ``sameAccountSinceKey`` holds when it joined, so Your Devices and onboarding can say it
/// is waiting for another device.
extension SyncCoordinator {
    /// The id of the statement this device admitted itself with, until a welcome answers it.
    nonisolated static let sameAccountAdmissionKey = "sync.sameAccount.admission"
    /// When this device admitted itself, in seconds since 1970, until a welcome answers it or
    /// its first catch-up ends.
    nonisolated static let sameAccountSinceKey = "sync.sameAccount.since"
    /// Whether the journal's devices were sent this device's admission.
    private nonisolated static let sameAccountAnnouncedKey = "sync.sameAccount.announced"

    nonisolated static var sameAccountAdmission: String? {
        UserDefaults.standard.string(forKey: sameAccountAdmissionKey)
    }

    /// Whether this build joins and founds through the account: the relay carries sync, and no
    /// development folder names the members.
    nonisolated static var joinsByAccount: Bool {
        folder == nil && relayURL != nil
    }

    /// A welcome arrived, a code join installed another welcome, or sync stopped here.
    nonisolated static func clearSameAccountWait() {
        for key in [sameAccountAdmissionKey, sameAccountSinceKey, sameAccountAnnouncedKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func clearSameAccountWait() {
        Self.clearSameAccountWait()
    }

    /// Stops saying this device waits for another once its first catch-up is over: one of the
    /// owner's devices answered it, or none is left to. The admission stays awaited, so a welcome
    /// that arrives later is still taken.
    func endSameAccountWaitIfCaughtUp(_ engine: SyncEngine) {
        Self.endSameAccountWait(awaitingCatchUp: engine.replica.awaitingCatchUp)
    }

    nonisolated static func endSameAccountWait(awaitingCatchUp: Bool, defaults: UserDefaults = .standard) {
        guard !awaitingCatchUp, defaults.object(forKey: sameAccountSinceKey) != nil else { return }
        defaults.removeObject(forKey: sameAccountSinceKey)
    }

    /// Before the engine starts: when sync is on and this device holds no record for the journal
    /// it would sync, and the account's journal can be joined with its key, signs this device
    /// into it under a fresh identity and installs it as a welcome would be. Sync then starts on
    /// that journal and waits for a catch-up, and the next pass tells the journal's devices.
    ///
    /// Answers `false` when the join waits for the person: this device holds records, which
    /// joining would merge into the account's journal, and they have not agreed to that
    /// (``accountMerge``). Sync must not start then: started on a journal of its own, it would
    /// find the account's and start over without end.
    func joinSameAccountIfAlone(stateDirectory: URL) async -> Bool {
        // Read first, so nothing below awaits: the question and its answer are taken and the
        // journal joined in one turn, and a `foundRecord` cannot run between finding no record
        // and installing one, which would found a second journal on the account.
        let name = await MainActor.run { SyncDeviceInfo.name }
        let asked = accountMerge
        accountMerge = nil
        // The person's yes holds for this start alone: a start that does not join the journal
        // they agreed to asks again when that journal is found later.
        let approved = approvedAccountMerge
        approvedAccountMerge = nil
        // The copy set aside for that yes belongs to no merge unless this start joins.
        var keepsCopy = approved == nil
        defer {
            if !keepsCopy { mergeCopy = nil }
        }
        guard Self.joinsByAccount, Self.isEnabled else { return true }
        guard applyPendingReplacement(stateDirectory: stateDirectory) else {
            // The replacement waits for its reset, and the question and its answer wait with it.
            accountMerge = asked
            approvedAccountMerge = approved
            keepsCopy = true
            return false
        }
        let members = SyncMembershipStore(stateDirectory: stateDirectory)
        let journal = members.joinedJournal ?? Self.relayJournal().journal
        // A record that is there, readable or not, is this device's journal.
        do {
            guard try members.record(for: journal) == nil else { return true }
        } catch {
            return true
        }
        let usable: SyncSameAccount.Usable?
        do {
            usable = try SyncSameAccount.usable()
        } catch {
            // Keychain locked: neither join nor found a split-brain local journal until unlocked.
            // The question and its answer wait with it.
            accountMerge = asked
            approvedAccountMerge = approved
            keepsCopy = true
            return false
        }
        guard let usable else { return true }
        // Only this device's own earlier ids are on the account's journal: it was that journal's
        // last device before a reinstall or a reset, and no device holds it. The item goes, and
        // the journal this device founds next is the account's.
        let others = usable.others(than: SyncIdentity.formerDevices())
        if others.isEmpty {
            SyncSameAccount.forget(usable.account.journal)
            log.notice("The account's journal had no other device and was dropped")
            return true
        }
        // Counted with no await: every caller names the journal's store before it calls.
        if approved?.journal != usable.account.journal, holdsRecordsInStartedStore() {
            let names = SyncMembershipRecord.Member.disambiguatedNames(in: usable.resolved.active)
            accountMerge = SyncAccountMerge(
                journal: usable.account.journal,
                devices: others.map { names[$0.device] ?? $0.displayName },
                deviceIDs: others.map(\.device),
                since: others.map(\.addedAt).min().map { Date(timeIntervalSince1970: Double($0) / 1000) },
            )
            log.notice("The account's journal waits for the merge question")
            // A launch reaches here with no sync screen open: the model the screens read takes
            // the question, so whatever shows it can.
            Task(name: "Show the merge question") { @MainActor in await SyncDevicesModel.shared.load() }
            return false
        }
        do {
            let identity = try SyncIdentity.load(renew: true)
            let record = try SyncSameAccount.admit(
                identity, into: usable, name: name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            )
            guard let admission = SyncSameAccount.admission(of: identity.device, in: record) else { return true }
            try members.install(record, device: identity.device, stateDirectory: stateDirectory)
            // On record before the engine starts and merges: an undo this device hears of in
            // its first pass finds the merge it undoes. The account's journal has devices that
            // sync, so it counts as holding entries.
            if let approved, approved.journal == usable.account.journal {
                recordMerge(journal: approved.journal, with: approved.devices, ids: approved.deviceIDs)
            }
            UserDefaults.standard.set(admission, forKey: Self.sameAccountAdmissionKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.sameAccountSinceKey)
            UserDefaults.standard.set(false, forKey: Self.sameAccountAnnouncedKey)
            log.notice("Joined the account's journal with its admission key")
        } catch {
            log.error("Account's journal not joined: \(String(describing: error), privacy: .public)")
        }
        return true
    }

    /// The running journal's record, founded here with an admission key when there is none, and
    /// the key left for the account when this build joins through it. Refuses to found a fresh
    /// local journal while iCloud Keychain is locked or already holds another usable journal
    /// (preventing a UI race from founding a split-brain journal before `joinSameAccountIfAlone`).
    func foundRecord(_ context: JoinContext, name: String) throws -> SyncMembershipRecord {
        if let existing = try context.members.record(for: context.journal) {
            return existing
        }
        if Self.joinsByAccount {
            if let usable = try SyncSameAccount.usable(), usable.account.journal != context.journal {
                Task(name: "Join the account's journal") { await self.restart() }
                return usable.account.record
            }
        }
        return try SyncSameAccount.foundIfNeeded(
            in: context.members, journal: context.journal, owner: context.owner, identity: context.identity,
            name: name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            storage: Self.joinsByAccount ? SyncSameAccount.storage : NoSecretStorage(),
        )
    }

    /// Founds the running journal's record as soon as sync runs, so the account's next device finds
    /// the key without this one opening Your Devices first. When the account's journal
    /// turned out to be another, sync starts again and joins that one.
    func foundForAccount(_ running: Running) async {
        guard Self.joinsByAccount else { return }
        let name = await MainActor.run { SyncDeviceInfo.name }
        guard let context = joinContext, context.identity.device == running.identity.device else { return }
        do {
            guard try running.members.record(for: context.journal) == nil else { return }
        } catch {
            return
        }
        let usable: SyncSameAccount.Usable?
        do {
            usable = try SyncSameAccount.usable()
        } catch {
            return
        }
        if let usable, usable.account.journal != context.journal {
            Task(name: "Join the account's journal") { await self.restart() }
            return
        }
        do {
            _ = try foundRecord(context, name: name)
        } catch {
            log.error("Journal not founded: \(String(describing: error), privacy: .public)")
        }
    }

    /// Sends the journal's devices the record holding this device's own admission, sealed from
    /// the admission key's courier: they cannot open what this device seals until they know its
    /// keys. Sent once; a later pass tries again after a failure.
    func announceSameAccountJoin(_ running: Running) async {
        guard Self.sameAccountAdmission != nil, !UserDefaults.standard.bool(forKey: Self.sameAccountAnnouncedKey),
              let base = Self.relayURL
        else { return }
        let journal = running.engine.replica.journal
        let me = running.identity.device
        guard let record = try? running.members.record(for: journal), let resolved = try? record.resolve(),
              resolved.isActive(me), let usable = try? SyncSameAccount.usable(), usable.account.journal == journal
        else { return }
        let recipients = resolved.active.filter { $0.device != me }.map {
            SyncRelayTransport.Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
        }
        let courier = SyncRelayTransport(
            base: base, identity: usable.key.courier, membership: SyncMembership(owner: resolved.owner),
        )
        do {
            if !recipients.isEmpty {
                try await courier.send(SyncControlEnvelope.membership(record).encoded, sealedFor: recipients)
            }
        } catch let SyncRelayError.undelivered(failed) where failed.count < recipients.count {
            // At least one other active device received it and will forward the record.
        } catch {
            log.error("Admission not sent: \(String(describing: error), privacy: .public)")
            return
        }
        UserDefaults.standard.set(true, forKey: Self.sameAccountAnnouncedKey)
    }

    /// Removes this device's own earlier ids that are still active in its journal: a reinstall
    /// or a reset left one there, listed in Your Devices and never acknowledging a batch. Waits
    /// for the first catch-up, so the removal names the shares and stops of the old id that
    /// this device's links record keeps, and keeps automatic joining as it was
    /// (``SyncSameAccount/removeFormer(_:journal:in:by:now:storage:)``).
    func removeFormerIDs(_ running: Running) {
        guard !running.engine.replica.awaitingCatchUp else { return }
        let former = SyncIdentity.formerDevices().filter { $0 != running.identity.device }
        guard !former.isEmpty else { return }
        do {
            let removed = try SyncSameAccount.removeFormer(
                former, journal: running.engine.replica.journal, in: running.members, by: running.identity,
                now: HybridClock.millis(Date()),
                storage: Self.joinsByAccount ? SyncSameAccount.storage : NoSecretStorage(),
            )
            if !removed.isEmpty {
                log.notice("Removed \(removed.count, privacy: .public) earlier ids of this device from its journal")
            }
        } catch {
            log.error("Earlier ids not removed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Whether the account's devices join another journal than `journal`, on a build that joins
    /// through the account: another device of the account kept its journal separate
    /// (``answerAccountMerge(merging:)``) or started one of its own, and its journal is the one
    /// new devices join. Your Devices says so on the devices still in `journal`.
    func accountJoinsAnotherJournal(than journal: UUID) -> Bool {
        Self.joinsByAccount && SyncSameAccount.isAvailable && SyncSameAccount.joinsAnotherJournal(than: journal)
    }

    /// How many devices the account's journal has besides this one: what the off state of
    /// Your Devices and onboarding's sync step say the switch joins.
    func accountDeviceCount() -> Int {
        guard Self.joinsByAccount else { return 0 }
        var own = Set(SyncIdentity.formerDevices())
        if let running { own.insert(running.identity.device) }
        return SyncSameAccount.otherDevices(except: own)
    }
}
