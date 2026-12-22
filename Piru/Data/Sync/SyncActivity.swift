import Foundation

/// When this device last finished a sync pass, and when it last heard from each other device:
/// what Sharing shows under each device. Kept in `UserDefaults`, out of every backup's journal.
nonisolated enum SyncActivity {
    private static let passKey = "sync.activity.pass"
    private static let heardKey = "sync.activity.heard"

    /// Saves a finished pass and the devices heard from, keeping the later reading per device.
    static func record(passAt now: Int64, heard: [SyncDeviceID: Int64]) {
        let defaults = UserDefaults.standard
        defaults.set(Double(now), forKey: passKey)
        var saved = defaults.dictionary(forKey: heardKey) as? [String: Double] ?? [:]
        for (device, at) in heard {
            saved[device.rawValue.uuidString] = max(saved[device.rawValue.uuidString] ?? 0, Double(at))
        }
        defaults.set(saved, forKey: heardKey)
    }

    /// Sync turned off or started over: nothing heard so far describes the next journal.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: passKey)
        UserDefaults.standard.removeObject(forKey: heardKey)
    }

    static var lastPass: Date? {
        let millis = UserDefaults.standard.double(forKey: passKey)
        return millis > 0 ? Date(timeIntervalSince1970: millis / 1000) : nil
    }

    /// When each device was last heard from, in one read: what ``SyncDevicesModel`` keeps for its rows.
    static var heard: [SyncDeviceID: Date] {
        let saved = UserDefaults.standard.dictionary(forKey: heardKey) as? [String: Double] ?? [:]
        var heard: [SyncDeviceID: Date] = [:]
        for (key, millis) in saved {
            guard let id = UUID(uuidString: key) else { continue }
            heard[SyncDeviceID(id)] = Date(timeIntervalSince1970: millis / 1000)
        }
        return heard
    }
}
