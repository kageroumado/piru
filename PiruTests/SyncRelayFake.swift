import CryptoKit
import Foundation
@testable import Piru

/// A relay in memory, answering through ``RelayStub``: it checks each request's signature, keeps
/// one inbox per mailbox with ids that sort by arrival, pages with `after`, and refuses a blob
/// whose length is not a bucket. Long polls answer at once.
final nonisolated class FakeRelay: @unchecked Sendable {
    struct Item {
        let id: String
        let blob: String
        let from: String
    }

    private let lock = NSLock()
    private var mailboxes: [String: [Item]] = [:]
    private var counter = 0
    private(set) var sends = 0
    private(set) var largestBlob = 0
    let pageSize = 64

    private(set) var base: URL = .temporaryDirectory

    init() {
        base = RelayStub.register { request in self.handle(request) }
    }

    private var full: Set<String> = []

    /// Makes `mailbox` have no room (or room again), as the relay's caps would.
    func setFull(_ mailbox: String, _ isFull: Bool = true) {
        lock.withLock {
            if isFull { full.insert(mailbox) } else { full.remove(mailbox) }
        }
    }

    /// What waits in `mailbox`, oldest first.
    func items(in mailbox: String) -> [Item] {
        lock.withLock { mailboxes[mailbox] ?? [] }
    }

    /// Puts `blob` in `mailbox` as sent by `from`.
    func deliver(_ blob: Data, to mailbox: String, from: String) {
        lock.withLock {
            counter += 1
            mailboxes[mailbox, default: []].append(Item(id: String(format: "%012d", counter), blob: blob.base64URLEncoded, from: from))
        }
    }

    // MARK: Join slots

    private struct Slot {
        var messages: [(number: Int, from: String, body: String)] = []
        var seats: [String] = []
        var spent = false
    }

    private var slots: [String: Slot] = [:]

    /// `/v1/join/{slot}` as the relay answers it: two seats, taken by the first two mailboxes
    /// that post or read; eight messages; 409 once spent, full, or held by two others. A read
    /// with nothing new waits briefly instead of long-polling.
    private func join(
        _ method: String, slot id: String, mailbox: String, query: [String: String], body: Data,
    ) -> (status: Int, body: Data, headers: [String: String]) {
        func seat(_ slot: inout Slot) -> Bool {
            if slot.seats.contains(mailbox) { return true }
            guard slot.seats.count < 2 else { return false }
            slot.seats.append(mailbox)
            return true
        }
        switch method {
        case "POST":
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: String],
                  let message = object["msg"]
            else { return (400, Data(), [:]) }
            let posted = lock.withLock {
                var slot = slots[id] ?? Slot()
                guard !slot.spent, slot.messages.count < 8, seat(&slot) else { return false }
                slot.messages.append((slot.messages.count + 1, mailbox, message))
                slots[id] = slot
                return true
            }
            return posted ? (204, Data(), [:]) : (409, Data(), [:])
        case "GET":
            let after = Int(query["after"] ?? "0") ?? 0
            for attempt in 0 ..< 20 {
                let read: [[String: Any]]? = lock.withLock {
                    var slot = slots[id] ?? Slot()
                    guard !slot.spent, seat(&slot) else { return nil }
                    slots[id] = slot
                    return slot.messages.filter { $0.number > after }.map { ["n": $0.number, "from": $0.from, "msg": $0.body] }
                }
                guard let read else { return (409, Data(), [:]) }
                if !read.isEmpty || attempt == 19 { return (200, Self.json(["msgs": read]), [:]) }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return (200, Self.json(["msgs": []]), [:])
        case "DELETE":
            lock.withLock {
                var slot = slots[id] ?? Slot()
                slot.spent = true
                slot.messages = []
                slots[id] = slot
            }
            return (204, Data(), [:])
        default:
            return (404, Data(), [:])
        }
    }

    private static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private func handle(_ request: RelayStub.Recorded) -> (status: Int, body: Data, headers: [String: String]) {
        guard let key = request.headers["Piru-Key"].flatMap(Data.init(base64URLEncoded:)),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              let time = request.headers["Piru-Time"].flatMap(Int64.init),
              let nonce = request.headers["Piru-Nonce"],
              let signature = request.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)),
              publicKey.isValidSignature(signature, for: RelayRequestSigner.signingString(
                  method: request.method, target: request.target, time: time, nonce: nonce, body: request.body,
              ))
        else { return (401, Data(), [:]) }
        let mailbox = RelayRequestSigner.mailbox(of: key)
        let components = URLComponents(string: request.target)
        let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let path = components?.path ?? ""
        if path.hasPrefix("/v1/join/") {
            return join(request.method, slot: String(path.dropFirst("/v1/join/".count)), mailbox: mailbox, query: query, body: request.body)
        }
        switch (request.method, path) {
        case ("POST", "/v1/send"):
            guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let to = body["to"] as? [String], let text = body["blob"] as? String,
                  let blob = Data(base64URLEncoded: text)
            else { return (400, Data(), [:]) }
            guard SyncSealedEnvelope.buckets.contains(blob.count) else { return (413, Data(), [:]) }
            let noRoom = lock.withLock { to.filter(full.contains) }
            // As the relay answers: 507 storing nothing when no recipient has room, else `{}`, or
            // `{"full":[…]}` naming those left out.
            guard noRoom.count < to.count else { return (507, Data(), [:]) }
            lock.withLock {
                sends += 1
                largestBlob = max(largestBlob, blob.count)
            }
            for recipient in to where !noRoom.contains(recipient) {
                deliver(blob, to: recipient, from: mailbox)
            }
            return (200, Self.json(noRoom.isEmpty ? [:] : ["full": noRoom]), [:])
        case ("GET", "/v1/inbox"):
            let after = query["after"]
            let page = lock.withLock {
                (mailboxes[mailbox] ?? []).filter { after == nil || $0.id > after! }.prefix(pageSize)
            }
            let items = page.map { ["id": $0.id, "blob": $0.blob, "from": $0.from, "at": 0] as [String: Any] }
            return (200, Self.json(["items": items]), [:])
        case ("POST", "/v1/ack"):
            let ids = Set((try? JSONSerialization.jsonObject(with: request.body) as? [String: [String]])?["ids"] ?? [])
            lock.withLock { mailboxes[mailbox]?.removeAll { ids.contains($0.id) } }
            return (204, Data(), [:])
        case ("DELETE", "/v1/mailbox"):
            lock.withLock { mailboxes[mailbox] = nil }
            return (204, Data(), [:])
        default:
            return (404, Data(), [:])
        }
    }
}
