// The name this device goes by, for the device lists sync shows (SyncDeviceInfo.name): the name
// the user gave it, else its maker and model. Read through Skip/AndroidPlatform.kt.

import Foundation
import SkipBridge
import SkipFuse

nonisolated enum AndroidDeviceName {
    /// The longest name sync accepts, in characters.
    static let maxLength = 64

    /// The device's name, at most ``maxLength`` characters; "Android" when the system gives none.
    static var current: String {
        let kotlin = try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidPlatform")
        let name = try? kotlin?.deviceName() as String?
        return fitted(name)
    }

    /// `name` trimmed and cut to ``maxLength`` characters; "Android" when nothing is left.
    static func fitted(_ name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Android" : String(trimmed.prefix(maxLength))
    }
}
