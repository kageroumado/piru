import Foundation
import PortableData
import Synchronization
import Testing

/// The engine on PortableData, the store the Android app syncs through: saved state, a crash
/// between the store's save and the ledger's, and catching up a new device. Envelopes are plain
/// JSON here; signing is tested where CryptoKit is.
@Suite("Sync engine on PortableData")
struct SyncEngineTests {
    let journal = UUID()
    let owner = UUID()
    let now: Int64 = 1_800_000_000_000

    private struct PlainCodec: SyncEnvelopeCodec {
        let device: SyncDeviceID

        private enum Envelope: Codable {
            case batch(SyncBatch)
            case reconcile(SyncReconcile.Message, SyncDeviceID)
        }

        func seal(_ batch: SyncBatch) throws -> Data {
            try JSONEncoder().encode(Envelope.batch(batch))
        }

        func seal(_ message: SyncReconcile.Message) throws -> Data {
            try JSONEncoder().encode(Envelope.reconcile(message, device))
        }

        func open(_ envelope: Data, membership: SyncMembership) -> SyncOpened {
            switch try? JSONDecoder().decode(Envelope.self, from: envelope) {
            case nil: .refused
            case let .batch(batch): membership.devices[batch.device] == nil ? .deferred : .batch(batch)
            case let .reconcile(message, sender): membership.devices[sender] == nil ? .deferred : .reconcile(message, from: sender)
            }
        }
    }

    private nonisolated enum Crash: Error {
        case now
    }

    /// A fault that throws the second time a commit comes: a crash between a merge's two commits.
    private nonisolated static func crashOnSecondCommit() -> @Sendable (SyncStateStore.Step) throws -> Void {
        let commits = CommitCount()
        return { step in
            guard step == .commit else { return }
            if commits.next() == 2 { throw Crash.now }
        }
    }

    private final nonisolated class CommitCount: Sendable {
        private let value = Mutex(0)

        /// One more, answering the count.
        func next() -> Int {
            value.withLock { value in
                value += 1
                return value
            }
        }
    }

    private final class Phone {
        let device: SyncDeviceID
        let store: TestStore
        let state: SyncStateStore
        let container: ModelContainer
        let engine: SyncEngine

        /// A phone with its own journal store and sync state file, or, given `relaunching`, the
        /// same phone started again over the files it left.
        init(journal: UUID, membership: SyncMembership, stateURL: URL, relaunching phone: Phone? = nil) throws {
            device = phone?.device ?? SyncDeviceID()
            store = phone?.store ?? TestStore()
            container = try store.container()
            state = try SyncStateStore(url: stateURL)
            engine = SyncEngine(
                container: container, state: state, codec: PlainCodec(device: device), membership: membership,
                journal: journal, device: device,
            )
        }

        func restart(stateURL: URL) throws -> Phone {
            try Phone(journal: engine.replica.journal, membership: engine.membership, stateURL: stateURL, relaunching: self)
        }

        func doses() throws -> [DoseEntry] {
            try ModelContext(container).fetch(FetchDescriptor<DoseEntry>()).sorted { $0.substance < $1.substance }
        }
    }

    private func stateURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "piru-sync-\(UUID().uuidString)/state.sqlite")
    }

    private func household(_ count: Int) throws -> ([Phone], [URL]) {
        let urls = (0 ..< count).map { _ in stateURL() }
        let phones = try urls.map { try Phone(journal: journal, membership: SyncMembership(owner: owner), stateURL: $0) }
        var membership = SyncMembership(owner: owner)
        for phone in phones {
            membership.devices[phone.device] = .init(person: owner, signingKey: Data(), agreementKey: Data())
        }
        for phone in phones {
            phone.engine.membership = membership
        }
        for phone in phones.dropFirst() {
            try settle(phone, with: phones[0])
        }
        return (phones, urls)
    }

    /// Runs a catch-up exchange from `initiator` until neither side has anything to answer.
    private func settle(_ initiator: Phone, with responder: Phone) throws {
        var crossing = try [initiator.engine.startReconciliation(with: responder.device, now: now)]
        var toResponder = true
        var rounds = 0
        while !crossing.isEmpty, rounds < 20 {
            let receiver = toResponder ? responder : initiator
            crossing = try crossing.flatMap { try receiver.engine.receive($0, now: now).map(\.envelope) }
            toResponder.toggle()
            rounds += 1
        }
    }

    private func log(_ substance: String, amount: Double, in phone: Phone, session: Session? = nil) throws {
        let context = ModelContext(phone.container)
        let entry = DoseEntry(substance: substance, amount: amount)
        if let session {
            entry.session = try context.fetch(FetchDescriptor<Session>()).first { $0.id == session.id }
        }
        context.insert(entry)
        try context.save()
    }

    @Test
    func `A crash after the store saved replays from the reopened file without echoing`() throws {
        let (phones, urls) = try household(2)
        let (a, b) = (phones[0], phones[1])
        try log("Caffeine", amount: 100, in: a)
        try a.engine.captureLocalChanges(now: now)
        let envelope = try #require(a.engine.outbox().first?.envelope)

        b.state.fault = Self.crashOnSecondCommit()
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: now + 1) }
        #expect(try b.doses().count == 1)

        let relaunched = try b.restart(stateURL: urls[1])
        try relaunched.engine.captureLocalChanges(now: now + 2)
        #expect(try relaunched.engine.outbox().isEmpty)
        #expect(try relaunched.state.applying() == nil)
        #expect(try relaunched.doses().map(\.amount) == [100])
    }

    @Test
    func `A crash between the marker and the store's save writes the merge on relaunch`() throws {
        let (phones, urls) = try household(2)
        let (a, b) = (phones[0], phones[1])
        try log("Caffeine", amount: 100, in: a)
        try a.engine.captureLocalChanges(now: now)
        let envelope = try #require(a.engine.outbox().first?.envelope)
        b.state.fault = { if $0 == .storeSave { throw Crash.now } }
        #expect(throws: Crash.self) { _ = try b.engine.receive(envelope, now: now + 1) }
        #expect(try b.doses().isEmpty)

        let relaunched = try b.restart(stateURL: urls[1])
        try relaunched.engine.captureLocalChanges(now: now + 2)
        #expect(try relaunched.doses().map(\.substance) == ["Caffeine"])
        #expect(try relaunched.engine.outbox().isEmpty)
        #expect(try relaunched.state.inbox().isEmpty)
    }

    @Test
    func `A new phone catches up on a session, its doses and a deletion`() throws {
        let (phones, _) = try household(2)
        let (a, b) = (phones[0], phones[1])
        let context = ModelContext(a.container)
        let session = Session(startDate: Date(timeIntervalSinceReferenceDate: 800_000_000.5), title: "Friday")
        context.insert(session)
        try context.save()
        for index in 0 ..< 210 {
            try log("Dose \(index)", amount: Double(index), in: a, session: session)
        }
        try a.engine.captureLocalChanges(now: now)
        let gone = try #require(ModelContext(a.container).fetch(FetchDescriptor<DoseEntry>()).first { $0.substance == "Dose 3" })
        let deleting = ModelContext(a.container)
        if let held = try deleting.fetch(FetchDescriptor<DoseEntry>()).first(where: { $0.id == gone.id }) {
            deleting.delete(held)
        }
        try deleting.save()

        var crossing = try [b.engine.startReconciliation(with: a.device, now: now + 10)]
        var toA = true
        var rounds = 0
        while !crossing.isEmpty, rounds < 20 {
            let receiver = toA ? a : b
            crossing = try crossing.flatMap { try receiver.engine.receive($0, now: now + 10).map(\.envelope) }
            toA.toggle()
            rounds += 1
        }
        #expect(try b.doses().count == 209)
        #expect(try b.doses().allSatisfy { $0.session?.id == session.id })
        let agreed = try a.engine.receive(b.engine.startReconciliation(with: a.device, now: now + 20), now: now + 20)
        #expect(agreed.count == 1)
        #expect(try agreed.flatMap { try b.engine.receive($0.envelope, now: now + 20) }.isEmpty)
    }

    @Test
    func `A summary has the one encoding here too`() throws {
        let message = try SyncReconcile.Message.summary(.init(
            journal: #require(UUID(uuidString: "33333333-3333-3333-3333-333333333333")),
            device: SyncDeviceID(#require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))), types: ["dose"],
            buckets: [SyncFingerprint(0xAB), SyncFingerprint(0)],
        ))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = try #require(String(bytes: encoder.encode(message), encoding: .utf8))
        #expect(text == #"{"summary":{"_0":{"buckets":["ab","0"],"device":"11111111-1111-1111-1111-111111111111","journal":"33333333-3333-3333-3333-333333333333","types":["dose"]}}}"#)
    }

    @Test
    func `Fingerprints match the reference here too`() throws {
        let device = try SyncDeviceID(#require(UUID(uuidString: "11111111-1111-1111-1111-111111111111")))
        let person = try #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222"))
        let key = try SyncRecordKey(type: "dose", id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001")))
        let stamp = HybridTimestamp(millis: now, counter: 0, device: device)
        let entry = SyncLedger.Entry(
            fields: ["amount": .init(SyncFieldWrite(value: .double(5), stamp: stamp))], created: stamp, author: person,
        )
        #expect(SyncReconcile.bucket(of: key) == 16)
        #expect(entry.fingerprint(of: key) == 0x71A1_F084_8D75_B4C3)
    }
}
