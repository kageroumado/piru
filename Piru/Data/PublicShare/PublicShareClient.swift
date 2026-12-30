import CryptoKit
import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Why a share server did not do what was asked. No case holds a share's id, an address or a
/// token, so an error can be logged or shown as it is.
nonisolated enum PublicShareError: Error, Equatable, Sendable {
    /// The server holds no share under that id: it expired, was revoked or was taken down.
    case gone
    /// The server did not take the manage token.
    case unauthorized
    /// The blob is larger than the server takes.
    case tooLarge
    /// This device's address has used up its creates or updates for now.
    case rateLimited(retryAfterSeconds: Int?)
    /// The server is busy or its storage is full.
    case unavailable(retryAfterSeconds: Int?)
    /// Each id tried was taken.
    case idTaken
    /// The server asks for more proof of work than this build does, or refused the work done.
    case proofOfWork
    /// The host answers, as something other than a share server this build speaks to.
    case notShareServer
    case certificate
    case noAnswer
    /// A status with no meaning of its own here.
    case refused(status: Int)
}

/// The requests a public link takes: one server, no account, no cookie. A redirect is refused,
/// so a manage token goes to the server the link was created on and nowhere else.
nonisolated struct PublicShareClient: Sendable {
    let server: PublicShareServer
    var session: URLSession = SyncRelayTransport.sharedSession

    /// What a share server says of itself.
    nonisolated struct Health: Decodable, Equatable, Sendable {
        let version: Int
        let maxBytes: Int
        let powBits: Int
        let defaultTTLSeconds: Int
        let maxTTLSeconds: Int
        /// Whether a link may last until nobody has opened it for ``inactivityExpirySeconds``.
        let allowsIndefinite: Bool
        let inactivityExpirySeconds: Int
    }

    /// How long a link lasts.
    nonisolated enum Lifetime: Equatable, Sendable {
        /// What the server gives a create that names nothing; on an update, what the link
        /// already has.
        case unchanged
        /// Until nobody has opened it for the server's idle time.
        case untilIdle
        /// This long from now, between an hour and a year.
        case seconds(Int)

        fileprivate var header: String? {
            switch self {
            case .unchanged: nil
            case .untilIdle: "0"
            case let .seconds(seconds): String(min(max(seconds, Limit.minTTL), Limit.maxTTL))
            }
        }
    }

    /// What the server says of a share it just stored. A share server tells no time finer than
    /// the hour, and an end is the server's to name: it is read from here and never worked out
    /// from a lifetime.
    nonisolated struct Receipt: Equatable, Sendable {
        /// When a link with a fixed lifetime ends: a whole UTC hour, the first at or after the
        /// lifetime has passed.
        var expiresAt: Date?
        /// When a link that ends when idle would end if nobody opened it again: a UTC midnight.
        var idleExpiresAt: Date?
    }

    nonisolated struct Created: Equatable, Sendable {
        let id: String
        /// The token the share's id derives from, which replaces and deletes it.
        let manageToken: Data
        let receipt: Receipt
    }

    private enum Limit {
        static let answerBytes = 1 << 16
        static let protocolVersion = 1
        static let minTTL = 3_600
        static let maxTTL = 31_536_000
        /// Ids tried before a create gives up. Two random 96-bit ids colliding is already a
        /// fault somewhere.
        static let ids = 3
        static let maxRetryAfter = 86_400
    }

    private enum Path {
        static let health = "api/s/health"
        static let challenge = "api/s/challenge"
        static let share = "api/s/"
    }

    private enum Header {
        static let ifNoneMatch = "If-None-Match"
        static let ttl = "X-TTL-Seconds"
        static let challenge = "X-PoW-Challenge"
        static let solution = "X-PoW-Solution"
        static let authorization = "Authorization"
        static let retryAfter = "Retry-After"
        static let expires = "X-Share-Expires"
        static let idleExpires = "X-Share-Idle-Expires"
    }

    /// The error text a server gives a create whose challenge or solution it does not take.
    private enum Refusal {
        static let challenge = "challenge"
        static let proofOfWork = "proof of work"
    }

    private nonisolated struct Challenge: Decodable {
        let challenge: String
        let bits: Int
    }

    private nonisolated struct Problem: Decodable {
        let error: String
    }

    // MARK: Health

    /// What the server says of itself, once it reads as a share server of this protocol.
    func health() async throws -> Health {
        let answer = try await send("GET", Path.health)
        guard answer.status == 200, let health = try? JSONDecoder().decode(Health.self, from: answer.data),
              health.version == Limit.protocolVersion
        else { throw PublicShareError.notShareServer }
        return health
    }

    // MARK: Create

    /// Stores a new share and answers with its id and the manage token the id derives from
    /// (``PublicShareLink/shareID(for:)``). `frame` is the padded snapshot
    /// (``PublicShareWire/frame(_:)``); it is sealed here because the id is part of what the
    /// seal authenticates, and an id the server already holds is replaced by a new token's.
    /// The proof of work is searched off the caller's actor and stops when the task is
    /// cancelled.
    func create(frame: Data, key: Data, lifetime: Lifetime = .unchanged) async throws -> Created {
        var headers = [Header.ifNoneMatch: "*"]
        headers[Header.ttl] = lifetime.header
        var staleChallenges = 0
        var idsTried = 0
        var manageToken = PublicShareLink.newManageToken()
        while true {
            let id = PublicShareLink.shareID(for: manageToken)
            headers[Header.authorization] = "Bearer \(PublicShareLink.bearer(manageToken))"
            let wire = try PublicShareWire.seal(frame: frame, id: id, key: key, nonce: AES.GCM.Nonce())
            let challenge = try await challenge()
            if challenge.bits > 0 {
                headers[Header.challenge] = challenge.challenge
                headers[Header.solution] = try await solution(of: challenge, id: id)
            }
            let answer = try await send("PUT", Path.share + id, headers: headers, body: wire)
            switch answer.status {
            case 201:
                return Created(id: id, manageToken: manageToken, receipt: answer.receipt)
            case 409:
                idsTried += 1
                guard idsTried < Limit.ids else { throw PublicShareError.idTaken }
                manageToken = PublicShareLink.newManageToken()
            case 400 where answer.problem == Refusal.challenge && staleChallenges == 0:
                // The challenge ran out while it was being solved. A new one is solved once.
                staleChallenges += 1
            case 400 where answer.problem == Refusal.challenge || answer.problem == Refusal.proofOfWork:
                throw PublicShareError.proofOfWork
            default:
                throw answer.failure
            }
        }
    }

    private func challenge() async throws -> Challenge {
        let answer = try await send("GET", Path.challenge)
        guard answer.status == 200 else { throw answer.failure }
        guard let challenge = try? JSONDecoder().decode(Challenge.self, from: answer.data) else {
            throw PublicShareError.notShareServer
        }
        return challenge
    }

    private func solution(of challenge: Challenge, id: String) async throws -> String {
        do {
            return try await PublicShareProofOfWork.solve(challenge: challenge.challenge, id: id, bits: challenge.bits)
        } catch is PublicShareProofOfWork.TooHard {
            throw PublicShareError.proofOfWork
        }
    }

    // MARK: Update and delete

    /// Replaces the share's blob. ``PublicShareError/gone`` when the server holds none under
    /// that id.
    func update(id: String, wire: Data, manageToken: Data, lifetime: Lifetime = .unchanged) async throws -> Receipt {
        var headers = [Header.authorization: "Bearer \(PublicShareLink.bearer(manageToken))"]
        headers[Header.ttl] = lifetime.header
        let answer = try await send("PUT", Path.share + id, headers: headers, body: wire)
        guard answer.status == 200 else { throw answer.failure }
        return answer.receipt
    }

    /// Deletes the share. ``PublicShareError/gone`` when the server holds none under that id,
    /// which a caller revoking a link reads as done.
    func delete(id: String, manageToken: Data) async throws {
        let answer = try await send("DELETE", Path.share + id, headers: [
            Header.authorization: "Bearer \(PublicShareLink.bearer(manageToken))",
        ])
        guard answer.status == 204 else { throw answer.failure }
    }

    // MARK: Requests

    private nonisolated struct Answer {
        let data: Data
        let http: HTTPURLResponse

        var status: Int {
            http.statusCode
        }

        /// The server's one-word reason for a refusal.
        var problem: String? {
            (try? JSONDecoder().decode(Problem.self, from: data))?.error
        }

        var receipt: Receipt {
            Receipt(expiresAt: date(Header.expires), idleExpiresAt: date(Header.idleExpires))
        }

        var failure: PublicShareError {
            switch status {
            case 401: .unauthorized
            case 404: .gone
            case 413: .tooLarge
            case 429: .rateLimited(retryAfterSeconds: retryAfter)
            case 503: .unavailable(retryAfterSeconds: retryAfter)
            default: .refused(status: status)
            }
        }

        private var retryAfter: Int? {
            http.value(forHTTPHeaderField: Header.retryAfter).flatMap(Int.init).map { min(max($0, 0), Limit.maxRetryAfter) }
        }

        private func date(_ header: String) -> Date? {
            http.value(forHTTPHeaderField: header).flatMap(Int.init).flatMap { seconds in
                seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil
            }
        }
    }

    private func send(
        _ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil,
    ) async throws -> Answer {
        var request = URLRequest(url: server.base.appending(path: path))
        request.httpMethod = method
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, http) = try await SyncRelayTransport.answer(to: request, in: session, limit: Limit.answerBytes)
            return Answer(data: data, http: http)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw SyncServerCheck.certificateCodes.contains(error.code) ? PublicShareError.certificate : PublicShareError.noAnswer
        } catch is SyncRelayError {
            throw PublicShareError.notShareServer
        }
    }
}
