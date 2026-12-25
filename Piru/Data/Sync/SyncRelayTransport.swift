import CryptoKit
import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// What a relay request can end in, without the mailbox ids, blobs or URLs it carried: errors
/// reach the sync log.
nonisolated enum SyncRelayError: Error, Equatable {
    /// 413: the blob is larger than the relay takes.
    case tooLarge
    /// 429: this device or its network sent too much: in the last minute, today's stored bytes,
    /// or new mailboxes this hour.
    case rateLimited(retryAfter: Duration? = nil)
    /// 507: no recipient's mailbox had room, and the relay stored nothing.
    case mailboxFull
    /// The relay stored the envelope for every recipient but these, whose mailboxes had no room.
    /// They are sent it again later, and only they.
    case undelivered([SyncDeviceID])
    /// 5xx: the relay could not answer. A 503 comes with `Retry-After`, carried as `retryAfter`:
    /// storage full, busy, or a request signed before the relay restarted.
    case unavailable(status: Int, retryAfter: Duration? = nil)
    /// Any other refusal, such as 401 for a bad signature, or for a clock still too far off after
    /// one re-signed try with the relay's time.
    case refused(status: Int)
    /// The request never got an answer (`URLError.Code` raw value).
    case network(code: Int)
    /// An answer this build cannot read, or one larger than its endpoint ever sends.
    case badAnswer
    /// A recipient the membership holds no keys for.
    case unknownRecipient

    var isUndelivered: Bool {
        if case .undelivered = self { true } else { false }
    }

    /// How long the relay asked this device to wait before asking again.
    var retryAfter: Duration? {
        switch self {
        case let .unavailable(_, retryAfter), let .rateLimited(retryAfter): retryAfter
        default: nil
        }
    }

    /// Whether the same request may succeed if sent again shortly.
    var isTransient: Bool {
        switch self {
        case .rateLimited, .unavailable: true
        case let .network(code): code != URLError.cancelled.rawValue
        default: false
        }
    }
}

/// What the logs show, which they show publicly: how many devices a send missed, never their ids.
nonisolated extension SyncRelayError: CustomStringConvertible {
    var description: String {
        switch self {
        case .tooLarge: "tooLarge"
        case let .rateLimited(retryAfter): "rateLimited(retryAfter: \(retryAfter.map { "\($0)" } ?? "nil"))"
        case .mailboxFull: "mailboxFull"
        case let .undelivered(devices): "undelivered(\(devices.count) devices)"
        case let .unavailable(status, retryAfter): "unavailable(status: \(status), retryAfter: \(retryAfter.map { "\($0)" } ?? "nil"))"
        case let .refused(status): "refused(status: \(status))"
        case let .network(code): "network(code: \(code))"
        case .badAnswer: "badAnswer"
        case .unknownRecipient: "unknownRecipient"
        }
    }
}

/// Carries envelopes through the Piru relay (relay protocol v1; `docs/protocol` in the piru-relay
/// repository).
///
/// The transport seals: the engine hands it a signed payload and the devices it is for, and it
/// seals one ``SyncSealedEnvelope`` per 32 recipients and sends it to their mailboxes. Incoming
/// blobs are opened here and handed on as the payload inside, which the engine still verifies
/// against the membership. A blob from a device the membership does not know yet stays on the
/// relay for a later pass, paged past (``incoming()``); a blob that fails to open, or comes from a
/// device the membership has removed, is acknowledged and dropped.
///
/// Every request is signed afresh, retries included, since the relay refuses a nonce twice.
nonisolated struct SyncRelayTransport: SyncTransport {
    static let defaultBaseURL = RelayHost.piru.url

    /// The most this device reads of one answer, by endpoint. A relay is whoever runs it, so an
    /// answer is cut off at what the protocol's own limits allow it to be: an inbox page is at
    /// most 64 items and 4 MiB of blobs, which is under 6 MiB as base64 in JSON; a join slot
    /// holds 8 messages of 16 KiB; everything else is a few hundred bytes.
    enum AnswerLimit {
        static let inbox = 8 << 20
        static let joinSlot = 512 << 10
        static let other = 64 << 10
        static let inboxItems = 64
        static let joinMessages = 8
        /// The longest wait a `Retry-After` is taken to ask for.
        static let retryAfter = 300
    }

    /// How transient failures are retried: `attempts` tries in all, waiting `delay`, then twice
    /// that, and so on, capped at `maxDelay`. A `Retry-After` answer sets the wait; one past
    /// `maxDelay` ends the request, and the next pass tries again.
    struct RetryPolicy: Sendable {
        var attempts = 3
        var delay: Duration = .seconds(1)
        var maxDelay: Duration = .seconds(30)
    }

    enum PushPlatform: String, Sendable {
        case apns
        case fcm
    }

    /// Shared ephemeral session reused across sync passes so TLS/HTTP2 connections stay warm and
    /// short-lived `SyncRelayTransport` values never leak un-invalidated `URLSession`s.
    static let sharedSession: URLSession = makeSession()

    let base: URL
    let identity: SyncIdentity
    /// Who this device sends to and accepts from: their X25519 keys seal and open envelopes, and
    /// their Ed25519 keys name their mailboxes.
    var membership: SyncMembership
    var session: URLSession = Self.sharedSession
    var retry = RetryPolicy()
    /// Seconds an inbox read waits for something to arrive when the mailbox is empty, 0…25.
    var wait = 0
    var clock: @Sendable () -> Date = { Date() }
    /// The relay's clock minus this device's, added to every signed time. `nil` is the offset
    /// this install keeps for the relay at ``base``.
    var clockOffset: SyncRelayClockOffset?
    /// Items this device cannot open yet; the running sync passes the set kept in its state.
    var held = SyncRelayHeldItems()
    /// Retired devices of the people this journal is shared with whose `membership` records are
    /// still opened, and nothing else they send: the person's own record, which this journal
    /// follows, reaches it from a device a thief's removal took out of this journal while that
    /// removal is undone in their own (relay protocol, "Linked people").
    var lateRecordSenders: Set<SyncDeviceID> = []

    /// This device's mailbox id.
    var mailbox: String {
        RelayRequestSigner.mailbox(of: identity.signingKey.publicKey.rawRepresentation)
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        // The longest a whole request may take, however slowly its answer trickles in.
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: RelayRedirectRefusal(), delegateQueue: nil)
    }

    // MARK: SyncTransport

    func send(_ envelope: Data, to devices: [SyncDeviceID]) async throws {
        let recipients = try devices.map { device in
            guard let member = membership.devices[device] else { throw SyncRelayError.unknownRecipient }
            return Recipient(device: device, signingKey: member.signingKey, agreementKey: member.agreementKey)
        }
        try await send(envelope, sealedFor: recipients)
    }

    /// A device an envelope is sealed for, named by its keys: a new device a welcome goes to is
    /// in no membership this device syncs under yet.
    struct Recipient: Sendable {
        let device: SyncDeviceID
        let signingKey: Data
        let agreementKey: Data
    }

    /// Seals `payload` for `recipients`, one envelope per 32 of them, and sends each to their
    /// mailboxes. Throws ``SyncRelayError/undelivered(_:)`` naming the recipients whose mailboxes
    /// had no room when the rest got it, and ``SyncRelayError/mailboxFull`` when none had room.
    func send(_ payload: Data, sealedFor devices: [Recipient]) async throws {
        let recipients = try devices.map { recipient in
            guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipient.agreementKey) else {
                throw SyncRelayError.unknownRecipient
            }
            return (device: recipient.device, key: key, mailbox: RelayRequestSigner.mailbox(of: recipient.signingKey))
        }
        var undelivered: [SyncDeviceID] = []
        var start = 0
        while start < recipients.count {
            let chunk = Array(recipients[start ..< min(start + SyncSealedEnvelope.maxRecipients, recipients.count)])
            start += chunk.count
            let blob = try SyncSealedEnvelope.seal(payload, from: identity, to: chunk.map { ($0.device, $0.key) })
            let body = try JSONEncoder().encode(SendRequest(to: chunk.map(\.mailbox), blob: blob.base64URLEncoded))
            let answer: Data
            do {
                answer = try await request("POST", "/v1/send", body: body)
            } catch SyncRelayError.mailboxFull {
                undelivered += chunk.map(\.device)
                continue
            }
            guard let sent = try? JSONDecoder().decode(SendAnswer.self, from: answer) else { throw SyncRelayError.badAnswer }
            let full = Set(sent.full ?? [])
            undelivered += chunk.filter { full.contains($0.mailbox) }.map(\.device)
        }
        guard undelivered.isEmpty else {
            throw undelivered.count == recipients.count ? SyncRelayError.mailboxFull : SyncRelayError.undelivered(undelivered)
        }
    }

    /// Sends `blob`, already sealed and padded to a bucket, to `mailboxes` as they are: a linked
    /// person's link mailbox (``SyncPersonLink``), which no membership names.
    func send(blob: Data, toMailboxes mailboxes: [String]) async throws {
        let body = try JSONEncoder().encode(SendRequest(to: mailboxes, blob: blob.base64URLEncoded))
        let answer = try await request("POST", "/v1/send", body: body)
        guard let sent = try? JSONDecoder().decode(SendAnswer.self, from: answer) else { throw SyncRelayError.badAnswer }
        if sent.full?.isEmpty == false { throw SyncRelayError.mailboxFull }
    }

    /// What waits in the mailbox, opened. Items from senders this device does not know yet are
    /// held (``held``) and paged past with `after`, so they never hold back newer ones; a held item
    /// is dropped after a week, or when its sender or all senders hold too many.
    func incoming() async throws -> [SyncIncoming] {
        let now = clock()
        var opened: [SyncIncoming] = []
        var dropped: [String] = []
        var cursor: String?
        for page in 0 ..< Self.maxPages {
            let items = try await inbox(after: cursor, wait: page == 0 ? wait : 0)
            var progressed = false
            var pageWaiting: [(id: String, from: String)] = []
            for item in items {
                switch open(item) {
                case let .opened(payload, sender):
                    opened.append(SyncIncoming(id: item.id, envelope: payload, sender: sender))
                    progressed = true
                case .waiting:
                    pageWaiting.append((id: item.id, from: item.from))
                case .dropped:
                    dropped.append(item.id)
                }
            }
            if !pageWaiting.isEmpty {
                dropped += held.holdBatch(pageWaiting, now: now)
            }
            held.release(opened.map(\.id) + dropped)
            // A page of held items alone is read past; one that gave something stops here, since
            // the pass acknowledges it and the next read starts after what is still held.
            guard !progressed, let last = items.last else { break }
            cursor = last.id
        }
        dropped += held.expired(now: now)
        if !dropped.isEmpty {
            try? await acknowledge(dropped)
        }
        return opened
    }

    /// Waits up to ``wait`` seconds for an item newer than `after` and answers the newest item id
    /// the relay returned, or `nil` when nothing arrived. Nothing is opened or acknowledged: the
    /// caller runs a pass.
    func waitForItems(after: String?) async throws -> String? {
        try await inbox(after: after, wait: wait).last?.id
    }

    /// The wait after the listener's `failures`-th failed long-poll in a row: 2, 4, … 60 s, and
    /// never less than the `Retry-After` the relay answered, since a 503 to a long-poll comes back
    /// at once.
    static func listenerBackoff(failures: Int, after error: any Error) -> Duration {
        let backoff = Duration.seconds(min(60, 1 << min(max(failures, 1), 6)))
        guard let asked = (error as? SyncRelayError)?.retryAfter else { return backoff }
        return max(backoff, asked)
    }

    /// Pages an inbox read may take: enough to read past every held item.
    static let maxPages = SyncRelayHeldItems.maxCount / 64 + 2

    /// One page of the mailbox: items newer than `after`, oldest first.
    func inbox(after: String?, wait: Int) async throws -> [InboxItem] {
        let wait = min(max(wait, 0), 25)
        var target = "/v1/inbox?wait=\(wait)"
        if let after {
            target += "&after=" + (after.addingPercentEncoding(withAllowedCharacters: Self.queryValue) ?? "")
        }
        let answer = try await request("GET", target, timeout: TimeInterval(wait + 20), limit: AnswerLimit.inbox)
        guard let inbox = try? JSONDecoder().decode(InboxAnswer.self, from: answer),
              inbox.items.count <= AnswerLimit.inboxItems, inbox.items.allSatisfy(\.isWellFormed)
        else { throw SyncRelayError.badAnswer }
        return inbox.items
    }

    private static let queryValue = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    func acknowledge(_ ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await request("POST", "/v1/ack", body: JSONEncoder().encode(AckRequest(ids: ids)))
    }

    // MARK: Mailbox and push

    /// Deletes this device's mailbox, what waits in it and its push token: sync was turned off here.
    func deleteMailbox() async throws {
        try await request("DELETE", "/v1/mailbox")
        held.removeAll()
    }

    /// Asks the relay to wake this device through `platform` when something arrives. An APNs
    /// `token` is the device token in lowercase hex; `sandbox` marks a development APNs token.
    func registerPush(token: String, platform: PushPlatform, sandbox: Bool) async throws {
        let body = try JSONEncoder().encode(PushRequest(platform: platform.rawValue, token: token, sandbox: sandbox))
        try await request("PUT", "/v1/push", body: body)
    }

    func unregisterPush() async throws {
        try await request("DELETE", "/v1/push")
    }

    // MARK: Opening

    /// Whether what `sender` sealed is taken: it is in the membership and not retired. The
    /// coordinator asks again for each envelope already opened once a membership merge in the
    /// same pass changes the membership, so a sender that merge retires is refused at once.
    func accepts(_ sender: SyncDeviceID, envelope: Data? = nil) -> Bool {
        if membership.devices[sender].map({ !$0.retired }) ?? false { return true }
        guard let envelope else { return false }
        return lateRecordSenders.contains(sender) && SyncControlEnvelope.isMembership(envelope)
    }

    private enum Opened {
        case opened(Data, sender: SyncDeviceID)
        case waiting
        case dropped
    }

    /// One inbox item opened. `from` is the mailbox the relay authenticated as sender, so it must
    /// be the mailbox of the device whose X25519 key opened the seal. A sender the membership
    /// holds as retired is dropped: control envelopes merge before the engine checks a batch, so
    /// opening one would let a removed device deliver membership statements.
    private func open(_ item: InboxItem) -> Opened {
        guard let blob = Data(base64URLEncoded: item.blob) else { return .dropped }
        do {
            let (payload, sender) = try SyncSealedEnvelope.open(blob, with: identity) { device in
                membership.devices[device].flatMap { try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0.agreementKey) }
            }
            guard accepts(sender, envelope: payload), let member = membership.devices[sender],
                  RelayRequestSigner.mailbox(of: member.signingKey) == item.from
            else { return .dropped }
            return .opened(payload, sender: sender)
        } catch SyncSealedEnvelope.OpenError.unknownSender {
            return .waiting
        } catch {
            return .dropped
        }
    }

    // MARK: Requests

    /// Sends one signed request, retrying transient failures by ``retry``, and answers the body of a
    /// 2xx. Each try is signed afresh, with the current time and a new nonce, so a request signed
    /// before a relay restart goes through on the next. A `Retry-After` within the policy's
    /// `maxDelay` is waited out; a longer one ends the request. A request sent `once` is retried
    /// only after an answer that says it took no effect (429, 5xx), never after no answer.
    ///
    /// A 401 `"clock"` answer carries the relay's time in `Piru-Server-Time`: the request learns
    /// ``clockOffset`` from it and is re-signed and sent once more, outside the retry count; a
    /// second `"clock"` answer fails as ``SyncRelayError/refused(status:)``. A 503 without
    /// `Retry-After` waits ``defaultRetryAfter``.
    ///
    /// The request is signed for the relay at ``base`` and no other (``RelayHost``), a redirect
    /// is an answer and is never followed (``RelayRedirectRefusal``), and at most `limit` bytes
    /// of the answer are read.
    @discardableResult
    func request(
        _ method: String, _ target: String, body: Data = Data(), timeout: TimeInterval = 30, once: Bool = false,
        limit: Int = AnswerLimit.other,
    ) async throws -> Data {
        let signer = RelayRequestSigner(key: identity.signingKey)
        guard let host = RelayHost(base: base), let url = URL(string: target, relativeTo: base)?.absoluteURL else {
            throw SyncRelayError.badAnswer
        }
        let clockOffset = clockOffset ?? .kept(for: host)
        var attempt = 1
        var delay = retry.delay
        var clockRetried = false
        while true {
            var request = URLRequest(url: url, timeoutInterval: timeout)
            request.httpMethod = method
            let time = Int64(clock().timeIntervalSince1970) + clockOffset.seconds
            let headers = try signer.headers(
                method: method, target: target, host: host, body: body, time: time, nonce: RelayRequestSigner.freshNonce(),
            )
            for (name, value) in headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
            if !body.isEmpty {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let failure: SyncRelayError
            var retryAfter: Duration?
            do {
                let (data, http) = try await Self.answer(to: request, in: session, limit: limit)
                if (200 ..< 300).contains(http.statusCode) { return data }
                if http.statusCode == 401, !clockRetried, Self.isClockRefusal(data),
                   let server = http.value(forHTTPHeaderField: "Piru-Server-Time").flatMap(Int64.init) {
                    clockRetried = true
                    clockOffset.learn(server: server, local: Int64(clock().timeIntervalSince1970))
                    continue
                }
                retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
                    .map { .seconds(min(max($0, 0), AnswerLimit.retryAfter)) }
                if http.statusCode == 503, retryAfter == nil { retryAfter = Self.defaultRetryAfter }
                failure = Self.error(status: http.statusCode, retryAfter: retryAfter)
            } catch let error as SyncRelayError {
                failure = error
            } catch let error as URLError {
                failure = .network(code: error.code.rawValue)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = .network(code: URLError.unknown.rawValue)
            }
            guard failure.isTransient, attempt < retry.attempts else { throw failure }
            // An unanswered request may have taken effect; a 429 or 5xx answer says it did not.
            if once, case .network = failure { throw failure }
            // A wait longer than the policy allows (storage full: 300 s) is left to a later pass.
            if let retryAfter, retryAfter > retry.maxDelay { throw failure }
            try await Task.sleep(for: max(retryAfter ?? delay, delay))
            attempt += 1
            delay = min(delay * 2, retry.maxDelay)
        }
    }

    /// Sends `request` and reads its answer, at most `limit` bytes of it: a longer one ends the
    /// load and fails as ``SyncRelayError/badAnswer``. A redirect is refused whatever session
    /// carries the request. The read runs off the caller's actor.
    @concurrent
    static func answer(
        to request: URLRequest, in session: URLSession, limit: Int,
    ) async throws -> (Data, HTTPURLResponse) {
        #if canImport(FoundationNetworking)
            // This Foundation has no streamed read, so the whole body arrives before it is
            // measured; the session's resource timeout bounds what a relay can make it hold.
            let (data, response) = try await session.data(for: request, delegate: RelayRedirectRefusal())
            guard let http = response as? HTTPURLResponse, data.count <= limit else { throw SyncRelayError.badAnswer }
            return (data, http)
        #else
            let (bytes, response) = try await session.bytes(for: request, delegate: RelayRedirectRefusal())
            guard let http = response as? HTTPURLResponse, http.expectedContentLength <= Int64(limit) else {
                bytes.task.cancel()
                throw SyncRelayError.badAnswer
            }
            var body: [UInt8] = []
            body.reserveCapacity(min(limit, max(0, Int(http.expectedContentLength))))
            for try await byte in bytes {
                guard body.count < limit else {
                    bytes.task.cancel()
                    throw SyncRelayError.badAnswer
                }
                body.append(byte)
            }
            return (Data(body), http)
        #endif
    }

    /// The wait a 503 asks for when it names none.
    static let defaultRetryAfter: Duration = .seconds(5)

    static func error(status: Int, retryAfter: Duration? = nil) -> SyncRelayError {
        switch status {
        case 413: .tooLarge
        case 429: .rateLimited(retryAfter: retryAfter)
        case 507: .mailboxFull
        case 500 ..< 600: .unavailable(status: status, retryAfter: retryAfter)
        default: .refused(status: status)
        }
    }

    /// Whether a 401 body is the relay's `{"error":"clock"}`: the signed time was outside its window.
    private static func isClockRefusal(_ body: Data) -> Bool {
        (try? JSONDecoder().decode(ErrorAnswer.self, from: body))?.error == "clock"
    }

    // MARK: Wire

    private struct SendRequest: Encodable {
        let to: [String]
        let blob: String
    }

    /// `{}`, or `{"full":[mailbox…]}` naming the recipients that had no room.
    private struct SendAnswer: Decodable {
        let full: [String]?
    }

    struct InboxItem: Decodable {
        let id: String
        let blob: String
        let from: String

        /// Whether the id and the sender have the shapes a relay gives them: the id goes back to
        /// the relay in a query and into this device's sync state, and the sender is compared
        /// with mailbox ids.
        var isWellFormed: Bool {
            (1 ... 64).contains(id.utf8.count) && id.utf8.allSatisfy(Self.isIDByte)
                && from.utf8.count == 43 && from.utf8.allSatisfy(Self.isIDByte)
        }

        /// A character of base64url text.
        private static func isIDByte(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                 UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "-"), UInt8(ascii: "_"): true
            default: false
            }
        }
    }

    private struct InboxAnswer: Decodable {
        let items: [InboxItem]
    }

    private struct ErrorAnswer: Decodable {
        let error: String
    }

    private struct AckRequest: Encodable {
        let ids: [String]
    }

    private struct PushRequest: Encodable {
        let platform: String
        let token: String
        let sandbox: Bool
    }
}

/// Answers every redirect with "no": the 3xx stands as the relay's answer, and the request, with
/// its signature and this device's address, goes to no host the relay names.
final nonisolated class RelayRedirectRefusal: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void,
    ) {
        completionHandler(nil)
    }
}
