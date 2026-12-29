import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// A relay this device cannot reach: every request fails as `error` does.
private struct UnreachableRendezvous: SyncJoinRendezvous {
    let error: SyncRelayError

    func post(_: Data, to _: String) async throws {
        throw error
    }

    func messages(in _: String, after _: Int, wait _: Int) async throws -> [SyncJoinSlotMessage] {
        throw error
    }

    func spend(_: String) async throws {
        throw error
    }
}

/// Holds a join's setup until the test opens it.
@MainActor
private final class SetupGate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    var isWaiting: Bool {
        waiter != nil
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

@MainActor
@Suite("Sync join: the new device's confirmation", .serialized)
struct SyncJoinGuestFlowTests {
    private let slots = FakeSlots()
    private let mail = FakeMail()
    private let host = JoinDevice("Mac")
    private let guest = JoinDevice("Pixel")
    private let code = SyncJoinCode.random()

    private final class Installs {
        var journals: [UUID] = []
        var setups = 0
    }

    private func model(_ installs: Installs, holdings: SyncJoinHoldings = .empty) -> SyncJoinModel {
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        return SyncJoinModel {
            installs.setups += 1
            return SyncJoinSetup(
                link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: holdings,
            ) { verified, _ in
                installs.journals.append(verified.welcome.journal)
            }
        }
    }

    private func until(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < end else { throw SyncJoinFailure.expired }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Runs the old device's side through the words, admits the new device and sends the welcome.
    private func hostAdmits(journal: UUID, secret: Data? = nil, holdings: SyncJoinHoldings = .empty) async throws {
        var record = try SyncMembershipRecord.found(
            journal: journal, person: UUID(), identity: host.keys, name: "Mac", platform: "macOS", now: 1,
        )
        let confirmation = try await host.hosting(code, in: slots, secret: secret, journal: journal, holdings: holdings)
        let welcome = try SyncJoinAdmission.admit(confirmation, into: &record, identity: host.keys, now: 2)
        await mail.deliver(welcome, to: confirmation.guest)
    }

    private var isConfirming: (SyncJoinModel) -> Bool {
        { if case .confirming = $0.phase { true } else { false } }
    }

    /// Confirming after both proofs checked out.
    private var isProved: (SyncJoinModel) -> Bool {
        { if case let .confirming(confirmation) = $0.phase { confirmation.scanned } else { false } }
    }

    private var isAskingToMerge: (SyncJoinModel) -> Bool {
        { if case .confirmingMerge = $0.phase { true } else { false } }
    }

    @Test
    func `A code from a link starts nothing until Join`() async throws {
        let installs = Installs()
        let link = try #require(DeepLink.decode(code.url))
        #expect(link.sheet == .syncJoin(code: code.text))
        let join = model(installs)
        defer { join.cancel() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(join.phase == .entering)
        #expect(installs.setups == 0)
        #expect(try await slots.messages(in: code.slot, after: 0).isEmpty)
    }

    @Test
    func `The new device shows the host's name and words, and installs nothing before They Match`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal)
        join.join(code.text)
        try await hostSide
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(confirmation.host.name == "Mac")
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isConfirming(join))

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `They Don't Match installs nothing and leaves the welcome unread`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text)
        try await hostSide
        try await until { isConfirming(join) }
        join.decline()
        try await Task.sleep(for: .milliseconds(100))
        #expect(join.phase == .declined)
        #expect(installs.journals.isEmpty)
        #expect(await mail.held[guest.keys.device] != nil)
    }

    @Test
    func `A code this device's camera scanned joins without the words once the old device adds it`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16), source: .camera)
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal, secret: invite.secret)
        join.join(code.text, scanned: invite)
        try await hostSide
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A link with a secret, opened on an empty device, still asks whose journal before joining`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16))
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal, secret: invite.secret)
        join.join(code.text, scanned: invite, hasEntries: false)
        try await hostSide
        try await until { isProved(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(confirmation.scanned)
        #expect(confirmation.host.name == "Mac")
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isConfirming(join))

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A scanned code on a device with entries asks before joining`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: code, secret: Data(repeating: 5, count: 16), source: .camera)
        async let hostSide: Void = hostAdmits(journal: UUID(), secret: invite.secret)
        join.join(code.text, scanned: invite, hasEntries: true)
        try await hostSide
        try await until { isAskingToMerge(join) }
        guard case let .confirmingMerge(confirmation) = join.phase else { return }
        #expect(confirmation.scanned)
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
        #expect(isAskingToMerge(join))
    }

    @Test
    func `A typed code on a device with entries asks about the merge after the words, then joins`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let journal = UUID()
        async let hostSide: Void = hostAdmits(journal: journal)
        join.join(code.text, hasEntries: true)
        try await until { isConfirming(join) }

        join.match()
        #expect(isAskingToMerge(join))
        try await hostSide
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)

        join.match()
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `Declining the merge installs nothing`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text, hasEntries: true)
        try await until { isConfirming(join) }
        join.match()
        #expect(isAskingToMerge(join))

        join.decline()
        #expect(join.phase == .declined)
        _ = try? await hostSide
        try await Task.sleep(for: .milliseconds(100))
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `A device whose own holdings say it has records asks about the merge, with both sides' holdings`() async throws {
        let installs = Installs()
        let mine = SyncJoinHoldings(owner: "Kiri", entries: 12, sessions: 3, medications: 2, hasRecords: true)
        let theirs = SyncJoinHoldings(owner: "Ely", entries: 40, sessions: 9, medications: 0, hasRecords: true)
        let join = model(installs, holdings: mine)
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID(), holdings: theirs)
        join.join(code.text)
        try await until { isConfirming(join) }
        join.match()
        try await hostSide

        guard case let .confirmingMerge(confirmation) = join.phase else {
            Issue.record("Expected the merge question, got \(join.phase)"); return
        }
        #expect(confirmation.guestHoldings == mine)
        #expect(confirmation.hostHoldings == theirs)
        #expect(confirmation.mergesJournals)
        #expect(confirmation.ownersDiffer)
        #expect(installs.journals.isEmpty)
    }

    @Test
    func `An empty device joins after the words alone`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let journal = UUID()
        let theirs = SyncJoinHoldings(owner: "Kiri", entries: 40, sessions: 9, medications: 1, hasRecords: true)
        async let hostSide: Void = hostAdmits(journal: journal, holdings: theirs)
        join.join(code.text)
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(!confirmation.mergesJournals)
        #expect(!confirmation.ownersDiffer)

        join.match()
        try await hostSide
        try await until { join.phase == .joined }
        #expect(installs.journals == [journal])
    }

    @Test
    func `A merge whose copy cannot be set aside stops saying so, on either device`() async throws {
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        let join = SyncJoinModel { [guest] in
            SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in
                throw SyncJoinLocalData.CopyFailed()
            }
        }
        defer { join.cancel() }
        async let hostSide: Void = hostAdmits(journal: UUID())
        join.join(code.text)
        try await until { isConfirming(join) }
        join.match()
        try await hostSide
        try await until { join.phase == .stopped(.noCopy) }
        #expect(SyncJoinProblem.admitting(SyncJoinLocalData.CopyFailed(), guest: "Pixel") == .noCopy)
    }

    @Test
    func `A join that cannot reach the server says to check the connection, and the code is not blamed`() async throws {
        let offline = SyncJoinLink(
            rendezvous: UnreachableRendezvous(error: .network(code: URLError.notConnectedToInternet.rawValue)),
            delivery: mail, inbox: mail,
        )
        let join = SyncJoinModel {
            SyncJoinSetup(link: offline, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in }
        }
        defer { join.cancel() }
        join.join(code.text)
        try await until { join.phase == .stopped(.connection) }
        #expect(SyncJoinProblem.admitting(SyncRelayError.network(code: -1003), guest: "Pixel") == .connection)
        #expect(SyncJoinProblem.failure(SyncRelayError.refused(status: 500)) == .failed)
    }

    @Test
    func `A join cancelled while its setup is made posts nothing, so no slot opens`() async throws {
        let installs = Installs()
        let gate = SetupGate()
        let link = SyncJoinLink(rendezvous: FakeRendezvous(slots: slots, mailbox: guest.mailbox), delivery: mail, inbox: mail)
        let join = SyncJoinModel {
            await gate.wait()
            installs.setups += 1
            return SyncJoinSetup(link: link, me: guest.party, agreementKey: guest.keys.agreementKey, holdings: .empty) { _, _ in }
        }
        join.join(code.text)
        try await until { gate.isWaiting }
        join.cancel()
        gate.open()
        try await until { installs.setups == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await slots.messages(in: code.slot, after: 0).isEmpty)
        #expect(join.phase == .connecting)
    }

    @Test
    func `A scanned secret counts only while the field holds its code`() async throws {
        let installs = Installs()
        let join = model(installs)
        defer { join.cancel() }
        let invite = SyncJoinInvite(code: .random(), secret: Data(repeating: 5, count: 16))
        async let hostSide: Void = hostAdmits(journal: UUID(), secret: invite.secret)
        join.join(code.text, scanned: invite)
        try await hostSide
        try await until { isConfirming(join) }
        guard case let .confirming(confirmation) = join.phase else { return }
        #expect(!confirmation.scanned)
    }
}
