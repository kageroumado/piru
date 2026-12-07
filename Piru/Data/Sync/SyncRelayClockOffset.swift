import Foundation

/// Seconds to add to this device's clock when signing a relay request: the relay's clock minus
/// this device's, learned from the `Piru-Server-Time` of a 401 `"clock"` refusal (relay protocol
/// v1, "Request authentication"). Kept within ±``maxMagnitude``, so one bad answer cannot move
/// every later signature by more than a day.
final nonisolated class SyncRelayClockOffset: @unchecked Sendable {
    static let maxMagnitude: Int64 = 24 * 60 * 60

    /// The offset of this install, kept in `UserDefaults` across launches.
    static let shared = SyncRelayClockOffset(defaultsKey: "sync.relay.clockOffset")

    private let lock = NSLock()
    private var stored: Int64
    private let defaultsKey: String?

    /// An offset kept in memory only, starting at `seconds`.
    init(seconds: Int64 = 0) {
        stored = seconds
        defaultsKey = nil
    }

    private init(defaultsKey: String) {
        self.defaultsKey = defaultsKey
        stored = Int64(UserDefaults.standard.integer(forKey: defaultsKey))
    }

    var seconds: Int64 {
        lock.withLock { stored }
    }

    /// Learns the offset from the relay's time `server` against this device's time `local`, and
    /// answers the offset kept.
    @discardableResult
    func learn(server: Int64, local: Int64) -> Int64 {
        let offset = min(max(server - local, -Self.maxMagnitude), Self.maxMagnitude)
        lock.withLock {
            stored = offset
            if let defaultsKey {
                UserDefaults.standard.set(Int(offset), forKey: defaultsKey)
            }
        }
        return offset
    }
}
