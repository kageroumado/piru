import Foundation

/// The push token this device's relay mailbox wakes it through (relay protocol v1, `PUT /v1/push`).
///
/// The host hands over each token the system issues (``tokenArrived(_:)``); the coordinator then
/// registers it while sync runs over the relay. A token goes to the relay at most once per launch
/// for each mailbox, and again at once when the system issues a different one. Turning sync off
/// deletes the mailbox, and its token with it (``forget()``); Reset Sync moves to a new mailbox,
/// so the old one's token is deleted first (``unregister(over:)``).
@DatabaseActor
final class SyncPushRegistration {
    static let shared = SyncPushRegistration()

    /// One token as the relay takes it.
    nonisolated struct Token: Equatable, Sendable {
        let platform: SyncRelayTransport.PushPlatform
        /// An APNs token in lowercase hex.
        let value: String
        /// A development (sandbox) APNs token.
        let sandbox: Bool

        /// An APNs token from the bytes the system hands the app delegate.
        static func apns(_ token: Data, sandbox: Bool) -> Token {
            Token(platform: .apns, value: token.map { String(format: "%02x", $0) }.joined(), sandbox: sandbox)
        }
    }

    /// The newest token the system issued this launch.
    private(set) var token: Token?
    /// What the relay holds from this launch: the mailbox and the token sent to it.
    private var registered: (mailbox: String, token: Token)?
    private var sending: (mailbox: String, token: Token)?

    func tokenArrived(_ token: Token) {
        self.token = token
    }

    /// Sends the current token to `relay`'s mailbox unless this launch already did, or a send of
    /// it is under way. Answers whether it sent.
    @discardableResult
    func register(over relay: SyncRelayTransport) async throws -> Bool {
        guard let token else { return false }
        let mailbox = relay.mailbox
        let wanted = (mailbox: mailbox, token: token)
        if let registered, registered == wanted { return false }
        if let sending, sending == wanted { return false }
        sending = wanted
        defer { if let sending, sending == wanted { self.sending = nil } }
        try await relay.registerPush(token: token.value, platform: token.platform, sandbox: token.sandbox)
        registered = wanted
        return true
    }

    /// Deletes the token from `relay`'s mailbox: the device is leaving that mailbox for another.
    func unregister(over relay: SyncRelayTransport) async throws {
        forget()
        try await relay.unregisterPush()
    }

    /// The relay holds no token from this device any more (its mailbox was deleted): the next
    /// ``register(over:)`` sends again.
    func forget() {
        registered = nil
        sending = nil
    }
}

/// What the host platform does for sync's push. Apple hosts set ``requestToken`` to register
/// with APNs; a host without push leaves it unset, and sync polls instead.
@MainActor
enum SyncPushHost {
    /// Asks the system for this device's push token; it arrives through
    /// ``SyncCoordinator/pushTokenArrived(_:)``, this launch's first time and every later time.
    static var requestToken: (() -> Void)?
}

/// Waking for a push: one pass, joined with any pass already running, inside the time the system
/// gives.
nonisolated enum SyncWake {
    /// Runs `pass` and returns once no pass is in flight. `pass` follows the coordinator's rule: one
    /// asked for while another runs makes the running one go round again and returns at once. So
    /// waiting out `inFlight` waits for a pass that started after this call, and never starts a
    /// second one beside it.
    @DatabaseActor
    static func passAndWait(
        pass: @DatabaseActor () async -> Void, inFlight: @DatabaseActor () -> Bool,
        poll: Duration = .milliseconds(50),
    ) async {
        await pass()
        while inFlight() {
            try? await Task.sleep(for: poll)
        }
    }

    /// `work`'s answer if it comes within `limit`, else `nil`. `work` runs on after `limit`, in its
    /// own task: a pass cut short would only be retried by the next one.
    static func within<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async -> T) async -> T? {
        let answer = FirstAnswer<T?>()
        return await withCheckedContinuation { continuation in
            answer.waiting(continuation)
            Task(name: "Sync wake") { await answer.give(work()) }
            Task(name: "Sync wake deadline") {
                try? await Task.sleep(for: limit)
                answer.give(nil)
            }
        }
    }

    /// Resumes one continuation with the first value given; later values are dropped.
    private final class FirstAnswer<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Never>?

        func waiting(_ continuation: CheckedContinuation<T, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        func give(_ value: T) {
            let continuation = lock.withLock {
                let waiting = self.continuation
                self.continuation = nil
                return waiting
            }
            continuation?.resume(returning: value)
        }
    }
}
