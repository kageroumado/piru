import CryptoKit
import Foundation
@testable import Piru

/// A relay in memory, answering through ``RelayStub``: it checks each request's signature, keeps
/// one inbox per mailbox with ids that sort by arrival, pages with `after`, and refuses a blob
/// whose length is not a bucket. Inbox long-polls answer at once; a join-slot read with nothing
/// new is held, without blocking any thread, until a message arrives or the slot is spent.
///
/// Its clock is ``clock``, this machine's unless a test sets it, and it refuses a signed time as the Go relay does
/// (`internal/relay/server.go`, `authed`): more than 300 s behind or 2 s ahead answers 401
/// `{"error":"clock"}` with `Piru-Server-Time`; a request signed for another relay's name answers
/// 401 `{"error":"host"}`; a bad signature answers 401 `{"error":"unauthorized"}`. ``refusePolls(_:retryAfter:)`` makes long-polls that find nothing
/// answer 503 `{"error":"busy"}` with `Retry-After`, as the relay does when it has no poll slot.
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
        base = RelayStub.register(responding: { request, answer in self.respond(request, answer) })
    }

    private var full: Set<String> = []
    private var now: @Sendable () -> Date = { Date() }
    private var pollRefusals = 0
    private var pollRetryAfter = 5
    private(set) var clockRefusals = 0

    /// The relay's clock, which signed times are checked against.
    var clock: @Sendable () -> Date {
        get { lock.withLock { now } }
        set { lock.withLock { now = newValue } }
    }

    /// The next `count` long-polls (inbox or join slot, `wait` > 0) that find nothing answer 503
    /// with `Retry-After: retryAfter`.
    func refusePolls(_ count: Int, retryAfter: Int = 5) {
        lock.withLock {
            pollRefusals = count
            pollRetryAfter = retryAfter
        }
    }

    /// A 503 for a long-poll with nothing to answer, or `nil` when it may wait. The caller holds
    /// ``lock``.
    private func refusedPollLocked(wait: Int, empty: Bool) -> RelayStub.Answer? {
        guard wait > 0, empty, pollRefusals > 0 else { return nil }
        pollRefusals -= 1
        return (503, Self.json(["error": "busy"]), ["Retry-After": String(pollRetryAfter)])
    }

    private static let clockSkewBehind: Int64 = 300
    private static let futureMargin: Int64 = 2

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

    // MARK: Push

    struct PushToken: Equatable {
        let platform: String
        let token: String
        let sandbox: Bool
    }

    private var pushTokens: [String: PushToken] = [:]
    private(set) var pushRegistrations = 0

    /// The push token `mailbox` registered, if any.
    func pushToken(of mailbox: String) -> PushToken? {
        lock.withLock { pushTokens[mailbox] }
    }

    /// `PUT /v1/push` as the relay checks it: all three fields, a known platform, an APNs token
    /// in hex.
    private func putPush(_ body: Data, mailbox: String) -> RelayStub.Answer {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let platform = object["platform"] as? String, let token = object["token"] as? String,
              let sandbox = object["sandbox"] as? Bool, ["apns", "fcm"].contains(platform),
              token.count >= 16, platform != "apns" || token.allSatisfy(\.isHexDigit)
        else { return (400, Self.json(["error": "bad platform or token"]), [:]) }
        lock.withLock {
            pushRegistrations += 1
            pushTokens[mailbox] = PushToken(platform: platform, token: token, sandbox: sandbox && platform == "apns")
        }
        return (204, Data(), [:])
    }

    // MARK: Join slots

    private struct Slot {
        var messages: [(number: Int, from: String, body: String)] = []
        var seats: [String] = []
        var spent = false
    }

    private var slots: [String: Slot] = [:]

    /// A slot read held until something arrives for it.
    private struct Waiter {
        let mailbox: String
        let after: Int
        let answer: @Sendable (RelayStub.Answer) -> Void
    }

    private var waiters: [String: [UUID: Waiter]] = [:]

    /// The longest a slot read with nothing new is held, in seconds. The client asks again when it
    /// ends, so a short hold keeps a test whose other side never posts from waiting out the whole
    /// `wait`.
    static let longPollHold: TimeInterval = 1

    /// `/v1/join/{slot}` as the relay answers it: two seats, taken by the first two mailboxes
    /// that post or read; eight messages; 409 once spent, full, or held by two others. A read
    /// with `wait` > 0 and nothing new is held until a message is posted or the slot is spent, for
    /// at most `wait` seconds or ``longPollHold``, whichever is shorter.
    private func join(
        _ method: String, slot id: String, mailbox: String, query: [String: String], body: Data,
        answer: @escaping @Sendable (RelayStub.Answer) -> Void,
    ) {
        switch method {
        case "POST":
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: String],
                  let message = object["msg"]
            else { return answer((400, Data(), [:])) }
            let posted = lock.withLock {
                var slot = slots[id] ?? Slot()
                guard !slot.spent, slot.messages.count < 8, Self.seat(mailbox, in: &slot) else { return false }
                slot.messages.append((slot.messages.count + 1, mailbox, message))
                slots[id] = slot
                return true
            }
            answer(posted ? (204, Data(), [:]) : (409, Data(), [:]))
            if posted { wake(id) }
        case "GET":
            let after = Int(query["after"] ?? "0") ?? 0
            let wait = Int(query["wait"] ?? "0") ?? 0
            let token = UUID()
            // Read and hold under one lock, so a post between the two cannot go unheard.
            let immediate: RelayStub.Answer? = lock.withLock {
                guard let read = readLocked(id, mailbox: mailbox, after: after) else { return (409, Data(), [:]) }
                if let refused = refusedPollLocked(wait: wait, empty: read.isEmpty) { return refused }
                guard read.isEmpty, wait > 0 else { return (200, Self.json(["msgs": read]), [:]) }
                waiters[id, default: [:]][token] = Waiter(mailbox: mailbox, after: after, answer: answer)
                return nil
            }
            if let immediate { return answer(immediate) }
            DispatchQueue.global().asyncAfter(deadline: .now() + min(Double(wait), Self.longPollHold)) {
                self.wake(id, only: token)
            }
        case "DELETE":
            lock.withLock {
                var slot = slots[id] ?? Slot()
                slot.spent = true
                slot.messages = []
                slots[id] = slot
            }
            answer((204, Data(), [:]))
            wake(id)
        default:
            answer((404, Data(), [:]))
        }
    }

    /// Seats `mailbox` in `slot` if it holds a seat already or one is free; answers whether it sits.
    private static func seat(_ mailbox: String, in slot: inout Slot) -> Bool {
        if slot.seats.contains(mailbox) { return true }
        guard slot.seats.count < 2 else { return false }
        slot.seats.append(mailbox)
        return true
    }

    /// What `mailbox` reads in slot `id` past message `after`, seating it, or `nil` when the slot
    /// is spent or two others hold it. The caller holds ``lock``.
    private func readLocked(_ id: String, mailbox: String, after: Int) -> [[String: Any]]? {
        var slot = slots[id] ?? Slot()
        guard !slot.spent, Self.seat(mailbox, in: &slot) else { return nil }
        slots[id] = slot
        return slot.messages.filter { $0.number > after }.map { ["n": $0.number, "from": $0.from, "msg": $0.body] }
    }

    /// Answers the reads held on slot `id` (only `token`'s, when given) with what they find now.
    private func wake(_ id: String, only token: UUID? = nil) {
        let answers: [(answer: @Sendable (RelayStub.Answer) -> Void, value: RelayStub.Answer)] = lock.withLock {
            let held = waiters[id] ?? [:]
            let woken = token.map { token in held.filter { $0.key == token } } ?? held
            for key in woken.keys {
                waiters[id]?[key] = nil
            }
            return woken.values.map { waiter in
                let value: RelayStub.Answer = if let read = readLocked(id, mailbox: waiter.mailbox, after: waiter.after) {
                    (200, Self.json(["msgs": read]), [:])
                } else {
                    (409, Data(), [:])
                }
                return (answer: waiter.answer, value: value)
            }
        }
        for (answer, value) in answers {
            answer(value)
        }
    }

    private static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    /// Answers `request` as the relay does: the signature and clock first, then the route. A
    /// join-slot read may answer later; everything else answers at once.
    private func respond(_ request: RelayStub.Recorded, _ answer: @escaping @Sendable (RelayStub.Answer) -> Void) {
        guard let host = RelayHost(base: base), request.headers["Piru-Host"] == host.name else {
            return answer((401, Self.json(["error": "host"]), [:]))
        }
        guard let key = request.headers["Piru-Key"].flatMap(Data.init(base64URLEncoded:)),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              let time = request.headers["Piru-Time"].flatMap(Int64.init),
              let nonce = request.headers["Piru-Nonce"],
              let signature = request.headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)),
              publicKey.isValidSignature(signature, for: RelayRequestSigner.signingString(
                  method: request.method, target: request.target, time: time, nonce: nonce, host: host, body: request.body,
              ))
        else { return answer((401, Self.json(["error": "unauthorized"]), [:])) }
        let now = Int64(clock().timeIntervalSince1970)
        if now - time > Self.clockSkewBehind || time - now > Self.futureMargin {
            lock.withLock { clockRefusals += 1 }
            return answer((401, Self.json(["error": "clock"]), ["Piru-Server-Time": String(now)]))
        }
        let mailbox = RelayRequestSigner.mailbox(of: key)
        let components = URLComponents(string: request.target)
        let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let path = components?.path ?? ""
        if path.hasPrefix("/v1/join/") {
            return join(
                request.method, slot: String(path.dropFirst("/v1/join/".count)), mailbox: mailbox, query: query,
                body: request.body, answer: answer,
            )
        }
        answer(route(request, path: path, query: query, mailbox: mailbox))
    }

    /// Every route but the join slots, for a request already authenticated as `mailbox`.
    private func route(
        _ request: RelayStub.Recorded, path: String, query: [String: String], mailbox: String,
    ) -> RelayStub.Answer {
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
            let wait = Int(query["wait"] ?? "0") ?? 0
            let (page, refused): (ArraySlice<Item>, RelayStub.Answer?) = lock.withLock {
                let found = (mailboxes[mailbox] ?? []).filter { after == nil || $0.id > after! }.prefix(pageSize)
                return (found, refusedPollLocked(wait: wait, empty: found.isEmpty))
            }
            if let refused { return refused }
            let items = page.map { ["id": $0.id, "blob": $0.blob, "from": $0.from, "at": 0] as [String: Any] }
            return (200, Self.json(["items": items]), [:])
        case ("POST", "/v1/ack"):
            let ids = Set((try? JSONSerialization.jsonObject(with: request.body) as? [String: [String]])?["ids"] ?? [])
            lock.withLock { mailboxes[mailbox]?.removeAll { ids.contains($0.id) } }
            return (204, Data(), [:])
        case ("DELETE", "/v1/mailbox"):
            lock.withLock {
                mailboxes[mailbox] = nil
                pushTokens[mailbox] = nil
            }
            return (204, Data(), [:])
        case ("PUT", "/v1/push"):
            return putPush(request.body, mailbox: mailbox)
        case ("DELETE", "/v1/push"):
            lock.withLock { pushTokens[mailbox] = nil }
            return (204, Data(), [:])
        default:
            return (404, Data(), [:])
        }
    }
}
