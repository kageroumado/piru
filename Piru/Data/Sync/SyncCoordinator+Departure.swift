import Foundation
import os

extension SyncCoordinator {
    /// How long Remove This Device waits for the relay to take this device's departure. Past it the reset
    /// goes on, and a device the word never reached lists this one until someone removes it there.
    private static let departureWait: Duration = .seconds(6)

    /// Remove This Device, before the mailbox goes: tells the journal's other active devices this one is
    /// leaving, so one of them signs its removal and none goes on listing it or sealing to it.
    /// Sent once, since the identity that could send it again is given up with the reset.
    /// `undoingMerge` marks it as the undo of a merge, which the other devices show. With sync
    /// off it goes out from what this device saved under `stateDirectory`, over a transport
    /// made for it.
    @discardableResult
    func announceDeparture(undoingMerge: Bool = false, stateDirectory: URL) async -> Bool {
        let journal: UUID, members: SyncMembershipStore, identity: SyncIdentity, transport: any SyncTransport
        if let running {
            guard running.transport is SyncRelayTransport else { return false }
            journal = running.engine.replica.journal
            members = running.members
            identity = running.identity
            transport = running.transport
        } else {
            let saved = SyncMembershipStore(stateDirectory: stateDirectory)
            guard let named = Self.namedJournal(in: saved), let relay = Self.idleRelay(),
                  let mine = try? SyncIdentity.saved()
            else { return false }
            journal = named
            members = saved
            identity = mine
            transport = relay
        }
        let sent = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await (try? SyncMembershipGossip.announceDeparture(
                    journal: journal, members: members, identity: identity, transport: transport, undoingMerge: undoingMerge,
                )) ?? false
            }
            group.addTask {
                try? await Task.sleep(for: Self.departureWait)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !sent {
            log.error("Departure not sent before the reset")
        }
        return sent
    }

    /// Takes another device's departure over the relay, from the sender it authenticated: signs
    /// that device's removal here. The journal the sender founds next is the account's, so the
    /// account's item is left as the sender's reset made it. A device that left to undo a merge
    /// this device can still undo is named on that merge (``SyncMergeUndo/undoneBy``). Answers
    /// whether the membership changed.
    func takeDeparture(_ departure: SyncDeviceDeparture, from sender: SyncDeviceID, running: Running) -> Bool {
        guard running.transport is SyncRelayTransport else { return false }
        let names = (try? running.members.record(for: running.engine.replica.journal)?.resolve())
            .map { SyncMembershipRecord.Member.disambiguatedNames(in: $0.active) } ?? [:]
        do {
            return try SyncMembershipGossip.takeDeparture(
                departure, from: sender, journal: running.engine.replica.journal, members: running.members,
                identity: running.identity, now: Self.now,
            ) { member in
                let label = names[member.device] ?? member.displayName
                guard departure.undoesMerge == true,
                      SyncMergeUndoStore.noteUndone(by: label, journal: departure.journal)
                else { return }
                Task(name: "Show a merge undone elsewhere") { @MainActor in await SyncDevicesModel.shared.load() }
            }
        } catch {
            log.error("Departure not taken: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}
