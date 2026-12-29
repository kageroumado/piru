import Foundation

/// When this device last finished a sync pass, and when it last heard from each other device:
/// what Sharing shows under each device. Kept in `UserDefaults`, out of every backup's journal.
nonisolated enum SyncActivity {
    /// Saves a finished pass and the devices heard from, keeping the later reading per device.
    static func record(passAt now: Int64, heard: [SyncDeviceID: Int64]) {
        Defaults[.syncActivityPass] = Double(now)
        var saved = Defaults[.syncActivityHeard]
        for (device, at) in heard {
            saved[device.rawValue.uuidString] = max(saved[device.rawValue.uuidString] ?? 0, Double(at))
        }
        Defaults[.syncActivityHeard] = saved
    }

    /// Sync turned off or started over: nothing heard so far describes the next journal.
    static func clear() {
        Defaults.remove(.syncActivityPass)
        Defaults.remove(.syncActivityHeard)
    }

    static var lastPass: Date? {
        let millis = Defaults[.syncActivityPass]
        return millis > 0 ? Date(timeIntervalSince1970: millis / 1000) : nil
    }

    /// When each device was last heard from, in one read: what ``SyncDevicesModel`` keeps for its rows.
    static var heard: [SyncDeviceID: Date] {
        let saved = Defaults[.syncActivityHeard]
        var heard: [SyncDeviceID: Date] = [:]
        for (key, millis) in saved {
            guard let id = UUID(uuidString: key) else { continue }
            heard[SyncDeviceID(id)] = Date(timeIntervalSince1970: millis / 1000)
        }
        return heard
    }
}
