import CryptoKit
import Foundation

/// Joining over the Piru relay (relay protocol v1, "Joining"): the code's slot is
/// `/v1/join/{slot}`, and the welcome travels as a sealed envelope to the new device's mailbox,
/// a ``SyncControlEnvelope/welcome(_:)`` sealed to its agreement key from the old device's.
///
/// Every request is signed with this device's key, so the relay seats the slot's two sides by
/// their mailboxes. The relay sees the slot id, the mailboxes and opaque message bytes; the code
/// and the words never leave the devices.
nonisolated struct SyncRelayJoin: SyncJoinRendezvous, SyncJoinWelcomeDelivery, SyncJoinWelcomeInbox {
    let relay: SyncRelayTransport

    init(relay: SyncRelayTransport) {
        self.relay = relay
    }

    init(base: URL, identity: SyncIdentity) {
        relay = SyncRelayTransport(base: base, identity: identity, membership: SyncMembership(owner: UUID()))
    }

    // MARK: Rendezvous

    /// Sent `once`: the relay numbers messages as they arrive, so a retry after an answer lost on
    /// the way back would post the message twice and break the exchange.
    func post(_ body: Data, to slot: String) async throws {
        let request = try JSONEncoder().encode(PostRequest(msg: body.base64URLEncoded))
        try await relay.request("POST", "/v1/join/\(slot)", body: request, once: true)
    }

    /// A 503 (the relay had no long-poll to spare) waits out its `Retry-After` and answers no
    /// messages, so the exchange asks again then, within its deadline, instead of failing the join.
    func messages(in slot: String, after: Int, wait: Int) async throws -> [SyncJoinSlotMessage] {
        let wait = min(max(wait, 0), 25)
        let answer: Data
        do {
            answer = try await relay.request(
                "GET", "/v1/join/\(slot)?after=\(after)&wait=\(wait)", timeout: TimeInterval(wait + 20),
                limit: SyncRelayTransport.AnswerLimit.joinSlot,
            )
        } catch let SyncRelayError.unavailable(_, retryAfter) {
            try await Task.sleep(for: Self.pollWait(retryAfter))
            return []
        } catch let SyncRelayError.rateLimited(retryAfter) {
            try await Task.sleep(for: Self.pollWait(retryAfter))
            return []
        }
        guard let read = try? JSONDecoder().decode(ReadAnswer.self, from: answer),
              read.msgs.count <= SyncRelayTransport.AnswerLimit.joinMessages
        else { throw SyncRelayError.badAnswer }
        return try read.msgs.map { message in
            guard let body = Data(base64URLEncoded: message.msg) else { throw SyncRelayError.badAnswer }
            return SyncJoinSlotMessage(number: message.number, from: message.from, body: body)
        }
    }

    /// How long a refused poll waits before the exchange asks again: what the relay asked for,
    /// between 1 and 25 s, so a relay answering "retry now" cannot make the join spin.
    private static func pollWait(_ retryAfter: Duration?) -> Duration {
        min(max(retryAfter ?? SyncRelayTransport.defaultRetryAfter, .seconds(1)), .seconds(25))
    }

    func spend(_ slot: String) async throws {
        try await relay.request("DELETE", "/v1/join/\(slot)")
    }

    // MARK: Welcome

    func deliver(_ welcome: SignedSyncJoinWelcome, to guest: SyncJoinParty) async throws {
        try await relay.send(SyncControlEnvelope.welcome(welcome).encoded, sealedFor: [
            SyncRelayTransport.Recipient(device: guest.device, signingKey: guest.signingKey, agreementKey: guest.agreementKey),
        ])
    }

    /// Reads the mailbox for an item from the old device's mailbox that opens with its agreement
    /// key as a welcome, acknowledges it and answers it. Every other item stays for sync passes.
    func takeWelcome(for confirmation: SyncJoinConfirmation) async throws -> SignedSyncJoinWelcome? {
        try await takeWelcome(for: confirmation, wait: 0)
    }

    func takeWelcome(for confirmation: SyncJoinConfirmation, wait: Int) async throws -> SignedSyncJoinWelcome? {
        let host = confirmation.host
        guard let hostKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: host.agreementKey) else {
            return nil
        }
        var cursor: String?
        for page in 0 ..< SyncRelayTransport.maxPages {
            let items = try await relay.inbox(after: cursor, wait: page == 0 ? wait : 0)
            for item in items where item.from == host.mailbox {
                guard let blob = Data(base64URLEncoded: item.blob),
                      let (payload, sender) = try? SyncSealedEnvelope.open(blob, with: relay.identity, senderKey: {
                          $0 == host.device ? hostKey : nil
                      }),
                      sender == host.device,
                      case let .welcome(welcome) = SyncControlEnvelope.peek(payload)
                else { continue }
                try await relay.acknowledge([item.id])
                return welcome
            }
            guard let last = items.last else { break }
            cursor = last.id
        }
        return nil
    }

    // MARK: Wire

    private struct PostRequest: Encodable {
        let msg: String
    }

    private struct ReadAnswer: Decodable {
        struct Message: Decodable {
            let number: Int
            let from: String
            let msg: String

            private enum CodingKeys: String, CodingKey {
                case number = "n"
                case from
                case msg
            }
        }

        let msgs: [Message]
    }
}
