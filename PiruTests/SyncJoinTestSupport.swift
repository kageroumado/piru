import Foundation
@testable import Piru

extension SyncJoinHoldings {
    /// A journal with nothing in it and no owner named.
    static let empty = SyncJoinHoldings(owner: "", entries: 0, sessions: 0, medications: 0, hasRecords: false)
}

extension SyncJoinOpenedHoldings {
    /// ``SyncJoinHoldings/empty`` under a fixed seed, for an exchange whose holdings a test does not read.
    static let empty = SyncJoinOpenedHoldings(holdings: .empty, seed: Data(repeating: 7, count: 32))
}

/// The relay's join slots in memory: numbered from 1, at most two senders and eight messages,
/// and gone once spent. Each device reaches it through a ``FakeRendezvous`` naming its mailbox.
actor FakeSlots {
    private var slots: [String: [SyncJoinSlotMessage]] = [:]
    private(set) var spent: Set<String> = []

    enum SlotError: Error {
        case closed
    }

    func post(_ body: Data, to slot: String, from mailbox: String) throws {
        guard !spent.contains(slot) else { throw SlotError.closed }
        var messages = slots[slot, default: []]
        let senders = Set(messages.map(\.from))
        guard messages.count < 8, senders.count < 2 || senders.contains(mailbox) else { throw SlotError.closed }
        messages.append(SyncJoinSlotMessage(number: messages.count + 1, from: mailbox, body: body))
        slots[slot] = messages
    }

    func messages(in slot: String, after: Int) throws -> [SyncJoinSlotMessage] {
        guard !spent.contains(slot) else { throw SlotError.closed }
        return slots[slot, default: []].filter { $0.number > after }
    }

    func spend(_ slot: String) {
        spent.insert(slot)
    }
}

struct FakeRendezvous: SyncJoinRendezvous {
    let slots: FakeSlots
    let mailbox: String

    func post(_ body: Data, to slot: String) async throws {
        try await slots.post(body, to: slot, from: mailbox)
    }

    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let deadline = ContinuousClock.now + .seconds(wait)
        repeat {
            let found = try await slots.messages(in: slot, after: after)
            if !found.isEmpty { return found }
            try await Task.sleep(for: .milliseconds(2))
        } while ContinuousClock.now < deadline
        return []
    }

    func spend(_ slot: String) async throws {
        await slots.spend(slot)
    }
}
