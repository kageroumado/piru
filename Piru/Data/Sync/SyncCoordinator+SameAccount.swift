import Foundation
import os

/// Joining on one Apple Account (``SyncSameAccount``): a device that turns sync on with no journal
/// of its own joins the account's journal with its admission key, and the device that founds a
/// journal leaves the key for the others.
///
/// While a device that joined this way waits for a welcome, ``sameAccountSinceKey`` holds when it
/// joined, so Settings ▸ Sharing and onboarding can say it is waiting for another device.
extension SyncCoordinator {
    /// The id of the statement this device admitted itself with, until a welcome answers it.
    nonisolated static let sameAccountAdmissionKey = "sync.sameAccount.admission"
    /// When this device admitted itself, in seconds since 1970, until a welcome answers it.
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

    /// Before the engine starts: when sync is on and this device holds no record for the journal
    /// it would sync, and the account's journal can be joined with its key, signs this device
    /// into it under a fresh identity and installs it as a welcome would be. Sync then starts on
    /// that journal and waits for a catch-up, and the next pass tells the journal's devices.
    func joinSameAccountIfAlone(stateDirectory: URL) async {
        guard Self.joinsByAccount, Self.isEnabled else { return }
        applyPendingReplacement(stateDirectory: stateDirectory)
        let members = SyncMembershipStore(stateDirectory: stateDirectory)
        let journal = members.joinedJournal ?? Self.relayJournal().journal
        // A record that is there, readable or not, is this device's journal.
        do {
            guard try members.record(for: journal) == nil else { return }
        } catch {
            return
        }
        guard let usable = try? SyncSameAccount.usable() else { return }
        do {
            let identity = try SyncIdentity.load(renew: true)
            let name = await MainActor.run { SyncDeviceInfo.name }
            let record = try SyncSameAccount.admit(
                identity, into: usable, name: name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            )
            guard let admission = SyncSameAccount.admission(of: identity.device, in: record) else { return }
            try members.install(record, device: identity.device, stateDirectory: stateDirectory)
            UserDefaults.standard.set(admission, forKey: Self.sameAccountAdmissionKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.sameAccountSinceKey)
            UserDefaults.standard.set(false, forKey: Self.sameAccountAnnouncedKey)
            log.notice("Joined the account's journal with its admission key")
        } catch {
            log.error("Account's journal not joined: \(String(describing: error), privacy: .public)")
        }
    }

    /// The running journal's record, founded here with an admission key when there is none, and
    /// the key left for the account when this build joins through it. Every founding goes through
    /// here, on this actor and with no await inside, so two callers never found one journal twice.
    func foundRecord(_ context: JoinContext, name: String) throws -> SyncMembershipRecord {
        try SyncSameAccount.foundIfNeeded(
            in: context.members, journal: context.journal, owner: context.owner, identity: context.identity,
            name: name, platform: SyncDeviceInfo.platform, now: HybridClock.millis(Date()),
            storage: Self.joinsByAccount ? SyncSameAccount.storage : NoSecretStorage(),
        )
    }

    /// Founds the running journal's record as soon as sync runs, so the account's next device finds
    /// the key without this one opening Settings ▸ Sharing first. When the account's journal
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
        } catch let error as SyncRelayError where error.isUndelivered {
            // The others have it, and whoever has it forwards the record.
        } catch {
            log.error("Admission not sent: \(String(describing: error), privacy: .public)")
            return
        }
        UserDefaults.standard.set(true, forKey: Self.sameAccountAnnouncedKey)
    }

    /// How many devices the account's journal has besides this one: what the off state of
    /// Settings ▸ Sharing and onboarding's sync step say Turn On Sync joins.
    func accountDeviceCount() -> Int {
        guard Self.joinsByAccount else { return 0 }
        let device = (try? SyncIdentity.storage.read()) == nil ? nil : (try? SyncIdentity.load())?.device
        return SyncSameAccount.otherDevices(except: running?.identity.device ?? device)
    }
}
