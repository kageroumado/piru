import Foundation

/// A `UserDefaults` suite that crosses isolation. `UserDefaults` is documented thread-safe, and
/// the SDK declares no `Sendable` conformance for it.
nonisolated struct SendableDefaults: @unchecked Sendable {
    let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }
}
