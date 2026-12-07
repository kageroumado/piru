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
        switch (request.method, components?.path ?? "") {
        case ("POST", "/v1/send"):
            guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let to = body["to"] as? [String], let text = body["blob"] as? String,
                  let blob = Data(base64URLEncoded: text)
            else { return (400, Data(), [:]) }
            guard SyncSealedEnvelope.buckets.contains(blob.count) else { return (413, Data(), [:]) }
            lock.withLock {
                sends += 1
                largestBlob = max(largestBlob, blob.count)
            }
            for recipient in to {
                deliver(blob, to: recipient, from: mailbox)
            }
            return (200, Self.json(["id": UUID().uuidString]), [:])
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
