import Foundation

/// Seconds to add to this device's clock when signing a relay request: the relay's clock minus
/// this device's, learned from the `Piru-Server-Time` of a 401 `"clock"` refusal (relay protocol
/// v1, "Request authentication"). Kept within ±``maxMagnitude``, so one bad answer cannot move
/// every later signature further than that.
///
/// Each relay has its own offset: a time one relay names says nothing about another's clock, and
/// must never date the requests this device signs for another.
final nonisolated class SyncRelayClockOffset: @unchecked Sendable {
    /// The widest offset kept for Piru's relay: a device whose clock is a day off still syncs.
    static let piruMagnitude: Int64 = 24 * 60 * 60
    /// The widest kept for any other relay, whose operator this device knows less about: a
    /// signed time this far ahead is refused by every relay once the real time catches up.
    static let ownMagnitude: Int64 = 10 * 60

    let maxMagnitude: Int64
    private let lock = NSLock()
    private var stored: Int64
    private let defaultsKey: String?

    /// An offset kept in memory only, starting at `seconds`.
    init(seconds: Int64 = 0, maxMagnitude: Int64 = SyncRelayClockOffset.piruMagnitude) {
        stored = seconds
        defaultsKey = nil
        self.maxMagnitude = maxMagnitude
    }

    private init(defaultsKey: String, maxMagnitude: Int64) {
        self.defaultsKey = defaultsKey
        self.maxMagnitude = maxMagnitude
        let kept = Int64(UserDefaults.standard.integer(forKey: defaultsKey))
        stored = min(max(kept, -maxMagnitude), maxMagnitude)
    }

    private static let defaultsPrefix = "sync.relay.clockOffset"
    private static let keptLock = NSLock()
    private nonisolated(unsafe) static var kept: [RelayHost: SyncRelayClockOffset] = [:]

    /// The offset this install keeps for `host` across launches, one instance per relay.
    static func kept(for host: RelayHost) -> SyncRelayClockOffset {
        keptLock.withLock {
            if let offset = kept[host] { return offset }
            let offset = host == .piru
                ? SyncRelayClockOffset(defaultsKey: defaultsPrefix, maxMagnitude: piruMagnitude)
                : SyncRelayClockOffset(defaultsKey: "\(defaultsPrefix).\(host.name)", maxMagnitude: ownMagnitude)
            kept[host] = offset
            return offset
        }
    }

    /// Forgets the offset kept for `host`: this device stopped using that relay.
    static func forget(_ host: RelayHost) {
        keptLock.withLock {
            kept[host] = nil
            UserDefaults.standard.removeObject(forKey: host == .piru ? defaultsPrefix : "\(defaultsPrefix).\(host.name)")
        }
    }

    var seconds: Int64 {
        lock.withLock { stored }
    }

    /// Learns the offset from the relay's time `server` against this device's time `local`, and
    /// answers the offset kept.
    @discardableResult
    func learn(server: Int64, local: Int64) -> Int64 {
        let offset = min(max(server - local, -maxMagnitude), maxMagnitude)
        lock.withLock {
            stored = offset
            if let defaultsKey {
                UserDefaults.standard.set(Int(offset), forKey: defaultsKey)
            }
        }
        return offset
    }
}
