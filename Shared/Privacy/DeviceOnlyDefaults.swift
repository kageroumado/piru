import Foundation
import os
import Synchronization

/// The calls a choice is read and written with, for a choice that lives in
/// `UserDefaults` or on this device alone (``DeviceOnlyDefaults``).
nonisolated protocol ChoiceStore {
    func object(forKey key: String) -> Any?
    func bool(forKey key: String) -> Bool
    func integer(forKey key: String) -> Int
    func double(forKey key: String) -> Double
    func string(forKey key: String) -> String?
    func date(forKey key: String) -> Date?
    /// A `[String: String]` dictionary; empty when unset.
    func stringMap(forKey key: String) -> [String: String]
    func set(_ value: Bool, forKey key: String)
    func set(_ value: Int, forKey key: String)
    func set(_ value: Double, forKey key: String)
    func set(_ value: String, forKey key: String)
    func set(_ value: Date, forKey key: String)
    func set(_ map: [String: String], forKey key: String)
    func removeObject(forKey key: String)
}

nonisolated extension UserDefaults: ChoiceStore {
    func date(forKey key: String) -> Date? {
        object(forKey: key) as? Date
    }

    func stringMap(forKey key: String) -> [String: String] {
        self.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func set(_ value: String, forKey key: String) {
        set(value as Any?, forKey: key)
    }

    func set(_ value: Date, forKey key: String) {
        set(value as Any?, forKey: key)
    }

    func set(_ map: [String: String], forKey key: String) {
        #if os(Android)
            // Skip's SharedPreferences defaults drop a dictionary; `androidDictionary(forKey:)` reads
            // this JSON text back.
            guard let data = try? JSONEncoder().encode(map), let text = String(bytes: data, encoding: .utf8) else { return }
            set(text as Any?, forKey: key)
        #else
            set(map as Any?, forKey: key)
        #endif
    }
}

/// Choices kept on this device alone: a file in the App Group container's
/// device-only folder (``ProfileRegistry/deviceOnlyFolderName``), which device
/// backups leave out.
///
/// What would tell a reader of a device backup that a decoy journal exists
/// lives here, never in `UserDefaults`, whose files every device backup
/// carries: which journal shows, the decoy's own choices, and the choices
/// kept per journal while the decoy shows (``PrivacySettings``). A restore
/// therefore brings back no decoy journal, and Decoy Journal is turned on
/// again from its template.
///
/// Read as `UserDefaults` is, by the app, the widgets and the Live Activity.
/// The file is read again only when its modification date moves, so a read
/// costs a `stat`. A file that exists but can't be read yet (a device not
/// unlocked since it started) answers as if nothing were set
/// (``isReadable``), and is never written over. A choice the file lacks is
/// read from where it was kept before it moved here (``movedKeys``), so an
/// extension that runs before the app has moved them reads what the app
/// last chose.
final nonisolated class DeviceOnlyDefaults: ChoiceStore, Sendable {
    static let fileName = "settings.json"

    /// The App Group's own, which every App Group suite reads in the app,
    /// the widgets and the Live Activity. The app takes in the choices the
    /// App Group defaults still hold from before they moved here
    /// (``movedKeys``); an extension only reads, so it never writes the file
    /// over while the app moves them.
    static let shared = DeviceOnlyDefaults(
        file: file(in: ProfileRegistry.containerURL),
        legacy: ProfileRegistry.groupDefaults,
        standardLegacy: .standard,
        writes: Bundle.main.bundleURL.pathExtension == "app",
    )

    static func file(in container: URL) -> URL {
        ProfileRegistry.deviceOnlyFolder(in: container).appendingPathComponent(fileName)
    }

    // MARK: - Values kept per profile

    static let profileValuesFileName = "profile-values.json"

    private static let profileStores = Mutex<[String: DeviceOnlyDefaults]>([:])

    /// The container whose device-only file keeps the values of a profile no journal file lists,
    /// in place of the one its defaults pair with: a test's scratch folder, as a test host signed
    /// without the App Group entitlement can't write the App Group's. The app never sets it.
    @TaskLocal static var unlistedProfilesContainer: URL?

    /// The values kept per profile for the decoy journal's profiles and people in `container`
    /// (``ProfileScope/deviceOnlyStore(for:beside:)``), in a file of their own beside the
    /// settings. They include data, arrays and dictionaries, and a build that knows only the
    /// settings file's five kinds of value sets aside a file holding another (``Value``). One
    /// store per container.
    static func profileValues(in container: URL) -> DeviceOnlyDefaults {
        let file = ProfileRegistry.deviceOnlyFolder(in: container).appendingPathComponent(profileValuesFileName)
        let path = file.standardizedFileURL.path
        return profileStores.withLock { stores in
            if let store = stores[path] { return store }
            let store = DeviceOnlyDefaults(file: URL(fileURLWithPath: path), writes: true, holdsCollections: true)
            stores[path] = store
            return store
        }
    }

    /// The values kept per profile beside this store's container.
    var profileValues: DeviceOnlyDefaults {
        Self.profileValues(in: container)
    }

    // MARK: - Another container

    private struct Pairing: Sendable {
        /// The suite, held so its identifier never comes back for another one.
        let held: SendableDefaults
        let store: DeviceOnlyDefaults
    }

    private struct Pairings {
        var bySuite: [ObjectIdentifier: Pairing] = [:]
        var byPath: [String: DeviceOnlyDefaults] = [:]
    }

    private static let pairings = Mutex(Pairings())

    /// The device-only choices that go with `defaults`: those of the
    /// container it was paired with (``pair(_:in:)``), and otherwise the App
    /// Group's (``shared``), whichever instance of the App Group suite it is.
    static func beside(_ defaults: UserDefaults) -> DeviceOnlyDefaults {
        let id = ObjectIdentifier(defaults)
        return pairings.withLock { $0.bySuite[id]?.store } ?? shared
    }

    /// Pair `defaults` with the device-only choices kept in `container`, for
    /// a profile directory over a container other than the App Group's (a
    /// test's scratch folder): every instance paired with one container reads
    /// one store. That store takes in the choices the first suite paired
    /// with it still holds from before they moved here, as the app's own does.
    @discardableResult
    static func pair(_ defaults: UserDefaults, in container: URL) -> DeviceOnlyDefaults {
        let path = file(in: container).standardizedFileURL.path
        guard path != file(in: ProfileRegistry.containerURL).standardizedFileURL.path else { return shared }
        let id = ObjectIdentifier(defaults)
        let held = SendableDefaults(defaults)
        let store = pairings.withLock { pairings in
            if let pairing = pairings.bySuite[id], pairing.store.path == path { return pairing.store }
            let store = pairings.byPath[path]
                ?? DeviceOnlyDefaults(
                    file: URL(fileURLWithPath: path), legacy: held.defaults, standardLegacy: held.defaults, writes: true,
                )
            pairings.byPath[path] = store
            pairings.bySuite[id] = Pairing(held: held, store: store)
            return store
        }
        store.moveInIfPending()
        return store
    }

    /// A choice that moved here: its key here, its key in the defaults it was
    /// kept in, which defaults those were, and its type.
    private struct Moved {
        enum Kind {
            case bool
            case integer
            case double
            case string
            case date
            /// A `[String: String]` dictionary, kept here as its JSON text
            /// (``DeviceOnlyDefaults/stringMap(forKey:)``).
            case stringMap
        }

        /// The App Group defaults, or the app's own standard defaults.
        enum Source {
            case group
            case standard
        }

        let key: String
        let old: String
        let source: Source
        let kind: Kind

        init(_ key: String, from old: String? = nil, in source: Source = .group, _ kind: Kind) {
            self.key = key
            self.old = old ?? key
            self.source = source
            self.kind = kind
        }
    }

    /// Each choice that moved here. A choice kept per journal had its decoy
    /// value under `<key>.decoy`.
    private static let movedKeys: [Moved] = [
        Moved("privacy.lens", .string),
        Moved("privacy.hidesDetails", from: "privacy.hidesDetails.decoy", .bool),
        Moved("privacy.blursAppSwitcher", from: "privacy.blursAppSwitcher.decoy", .bool),
        Moved("privacy.appLock.usesBiometrics", from: "privacy.appLock.usesBiometrics.decoy", .bool),
        Moved("privacy.appLock.lockDelay", from: "privacy.appLock.lockDelay.decoy", .integer),
        Moved("privacy.appLock.suspended", .bool),
        Moved("privacy.decoy.usesPasscode", .bool),
        Moved("privacy.decoy.allowsShortcut", .bool),
        Moved("privacy.decoy.everyLaunch", .bool),
        Moved("privacy.decoy.seed", .string),
        Moved("privacy.decoy.filledThrough", .date),
        Moved("privacy.decoy.returnProfile", .string),
        Moved("backup.autoICloudEnabled", from: "backup.autoICloudEnabled.decoy", .bool),
        Moved("backup.lastSuccessDate", from: "backup.lastSuccessDate.decoy", .double),
        // Which journal the watch logs into; while the decoy is bound, the
        // decoy's id (`WatchJournalBinding`).
        Moved("watchSync.boundJournal", in: .standard, .string),
        Moved("watchSync.generationOwners", in: .standard, .stringMap),
        Moved("watchSync.resetGenerations", in: .standard, .stringMap),
    ]

    /// The defaults `moved` was kept in before it moved here.
    private func legacyDefaults(for moved: Moved) -> UserDefaults? {
        switch moved.source {
        case .group: legacy?.defaults
        case .standard: standardLegacy?.defaults
        }
    }

    /// Take in every choice the legacy defaults still hold, until one pass
    /// has taken them all: a pass over a file that can't be read or written
    /// yet leaves the rest for the next read. A choice leaves the defaults
    /// only once this store's file holds it.
    private func moveInIfPending() {
        guard movePending.withLock({ $0 }) else { return }
        var moved = true
        for choice in Self.movedKeys {
            guard let defaults = legacyDefaults(for: choice),
                  let value = Self.value(of: choice, in: defaults) else { continue }
            if stored(forKey: choice.key) != nil || update({ $0[choice.key] = value }) {
                defaults.removeObject(forKey: choice.old)
            } else {
                moved = false
            }
        }
        if moved { movePending.withLock { $0 = false } }
    }

    /// The value `moved` had before it moved here, if `defaults` still holds it.
    private static func value(of moved: Moved, in defaults: UserDefaults) -> Value? {
        guard defaults.object(forKey: moved.old) != nil else { return nil }
        return switch moved.kind {
        case .bool: .bool(defaults.bool(forKey: moved.old))
        case .integer: .integer(defaults.integer(forKey: moved.old))
        case .double: .double(defaults.double(forKey: moved.old))
        case .string: defaults.string(forKey: moved.old).map(Value.string)
        case .date: (defaults.object(forKey: moved.old) as? Date).map(Value.date)
        case .stringMap: (defaults.dictionary(forKey: moved.old) as? [String: String])
            .flatMap(encodedMap).map(Value.string)
        }
    }

    private static func encodedMap(_ map: [String: String]) -> String? {
        (try? JSONEncoder().encode(map)).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    // MARK: - Storage

    /// A value the file keeps. Only ``profileValues(in:)``'s file takes the last three
    /// (``holdsCollections``): a build that knows only the first five sets aside a file
    /// holding another, and every shipped build reads the settings file.
    private enum Value: Codable, Sendable {
        case bool(Bool)
        case integer(Int)
        case double(Double)
        case string(String)
        case date(Date)
        case data(Data)
        case array([Value])
        case dictionary([String: Value])

        /// `object` as a property list, as `UserDefaults` holds one: Swift values, or the
        /// Foundation objects `UserDefaults` reads back. `nil` for anything else.
        init?(propertyList object: Any) {
            switch object {
            case let value as String: self = .string(value)
            case let value as Data: self = .data(value)
            case let value as Date: self = .date(value)
            case let value as [String: Any]:
                var entries: [String: Value] = [:]
                for (key, element) in value {
                    guard let entry = Value(propertyList: element) else { return nil }
                    entries[key] = entry
                }
                self = .dictionary(entries)
            case let value as [Any]:
                var elements: [Value] = []
                for element in value {
                    guard let entry = Value(propertyList: element) else { return nil }
                    elements.append(entry)
                }
                self = .array(elements)
            default:
                guard let number = Self.number(object) else { return nil }
                self = number
            }
        }

        /// A number as the type it was stored as. A Swift value is told by its type; an
        /// `NSNumber` read from `UserDefaults` by its encoding, where a `Bool` is a `char`.
        private static func number(_ object: Any) -> Value? {
            if type(of: object) == Bool.self, let value = object as? Bool { return .bool(value) }
            if type(of: object) == Int.self, let value = object as? Int { return .integer(value) }
            if type(of: object) == Double.self, let value = object as? Double { return .double(value) }
            guard let number = object as? NSNumber else { return nil }
            return switch String(cString: number.objCType) {
            case "c", "B": .bool(number.boolValue)
            case "f", "d": .double(number.doubleValue)
            default: .integer(number.intValue)
            }
        }

        /// One of the kinds only ``profileValues(in:)``'s file holds.
        var isCollection: Bool {
            switch self {
            case .data, .array, .dictionary: true
            case .bool, .integer, .double, .string, .date: false
            }
        }

        var object: Any {
            switch self {
            case let .bool(value): value
            case let .integer(value): value
            case let .double(value): value
            case let .string(value): value
            case let .date(value): value
            case let .data(value): value
            case let .array(values): values.map(\.object)
            case let .dictionary(values): values.mapValues(\.object)
            }
        }
    }

    private struct State {
        var values: [String: Value] = [:]
        var modified: Date?
        /// ``values`` holds the file: there is no file, or it was read.
        /// `false` for a file that exists and can't be read yet.
        var readable = false
        var loaded = false
        /// The file reads but does not decode, and is still in place: a
        /// store that only reads leaves it there, and nothing writes over it.
        var damaged = false
    }

    private let file: URL
    private let state = Mutex(State())
    /// Where the choices were kept before they moved here: the App Group
    /// defaults, and the app's standard defaults for those kept there.
    private let legacy: SendableDefaults?
    private let standardLegacy: SendableDefaults?
    /// This store moves them here, and has not taken them all yet.
    private let movePending: Mutex<Bool>

    private var path: String {
        file.standardizedFileURL.path
    }

    /// The app's own store: it moves the legacy choices here, and sets a
    /// file that does not decode aside. An extension's only reads.
    private let writes: Bool

    /// Whether the file may hold data, arrays and dictionaries: only
    /// ``profileValues(in:)``'s does (see ``Value``).
    private let holdsCollections: Bool

    /// A store over `file`, reading a choice it lacks from `legacy`, or from
    /// `standardLegacy` for one kept in the standard defaults. With `writes`
    /// it moves those choices here at its first read or write, and sets aside
    /// a file that does not decode. With `holdsCollections` it keeps data,
    /// arrays and dictionaries too.
    init(
        file: URL, legacy: UserDefaults? = nil, standardLegacy: UserDefaults? = nil, writes: Bool = false,
        holdsCollections: Bool = false,
    ) {
        self.file = file
        self.legacy = legacy.map(SendableDefaults.init)
        self.standardLegacy = standardLegacy.map(SendableDefaults.init)
        self.writes = writes
        self.holdsCollections = holdsCollections
        movePending = Mutex(writes && (legacy != nil || standardLegacy != nil))
    }

    /// The container whose device-only folder holds the file.
    var container: URL {
        file.deletingLastPathComponent().deletingLastPathComponent()
    }

    private func refresh(_ state: inout State) {
        let fm = FileManager.default
        let modified = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if state.loaded, state.readable, state.modified == modified { return }
        state.modified = modified
        state.loaded = true
        state.damaged = false
        guard let data = try? Data(contentsOf: file) else {
            state.values = [:]
            state.readable = !fm.fileExists(atPath: file.path)
            return
        }
        state.readable = true
        if let values = try? JSONDecoder().decode([String: Value].self, from: data) {
            state.values = values
            return
        }
        // Damaged: every choice is lost, and the store says so.
        state.values = [ChoiceKey<Bool>.deviceOnlyChoicesLost.name: .bool(true)]
        state.damaged = true
        guard writes else { return }
        // Set aside, never deleted, and a fresh file begins.
        let aside = file.deletingLastPathComponent()
            .appendingPathComponent("\(file.lastPathComponent).damaged-\(Int(Date().timeIntervalSince1970))")
        do {
            try fm.moveItem(at: file, to: aside)
            try write(state.values)
            state.damaged = false
            state.modified = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            Logger.privacy.notice("Device-only choices did not decode; the file was set aside")
        } catch {
            Logger.privacy.error("Damaged device-only choices not set aside: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func write(_ values: [String: Value]) throws {
        try ProfileRegistry.prepareDeviceOnlyFolder(for: file)
        try JSONEncoder().encode(values).write(to: file, options: .atomic)
    }

    /// Change the values and write the file. `false`, changing nothing, when
    /// the file can't be read yet or can't be written.
    @discardableResult
    private func update(_ change: (inout [String: Value]) -> Void) -> Bool {
        state.withLock { state in
            refresh(&state)
            guard state.readable, !state.damaged else {
                Logger.privacy.error("Device-only choices not saved: the file can't be read yet, or did not decode")
                return false
            }
            var values = state.values
            change(&values)
            do {
                try write(values)
            } catch {
                Logger.privacy.error("Device-only choices not saved: \(error.localizedDescription, privacy: .public)")
                return false
            }
            state.values = values
            state.modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            return true
        }
    }

    /// The value this store's file holds.
    private func stored(forKey key: String) -> Value? {
        state.withLock { state in
            refresh(&state)
            return state.values[key]
        }
    }

    /// The value the file holds, or else the one the choice had before it
    /// moved here.
    private func value(forKey key: String) -> Value? {
        moveInIfPending()
        if let value = stored(forKey: key) { return value }
        guard let moved = Self.movedKeys.first(where: { $0.key == key }),
              let defaults = legacyDefaults(for: moved) else { return nil }
        return Self.value(of: moved, in: defaults)
    }

    // MARK: - Reading

    /// The choices were lost to a file that did not decode, and no passcode
    /// has said since which journal shows.
    var choicesLost: Bool {
        self[.deviceOnlyChoicesLost]
    }

    /// A passcode said which journal shows: whatever was lost is settled.
    func forgetLostChoices() {
        remove(.deviceOnlyChoicesLost)
    }

    /// `false` while the file exists and can't be read yet: every choice
    /// then answers as if it were not set.
    var isReadable: Bool {
        moveInIfPending()
        return state.withLock { state in
            refresh(&state)
            return state.readable
        }
    }

    func object(forKey key: String) -> Any? {
        value(forKey: key)?.object
    }

    func bool(forKey key: String) -> Bool {
        if case let .bool(value) = value(forKey: key) { value } else { false }
    }

    func integer(forKey key: String) -> Int {
        if case let .integer(value) = value(forKey: key) { value } else { 0 }
    }

    func double(forKey key: String) -> Double {
        switch value(forKey: key) {
        case let .double(value): value
        case let .integer(value): Double(value)
        default: 0
        }
    }

    func string(forKey key: String) -> String? {
        if case let .string(value) = value(forKey: key) { value } else { nil }
    }

    func date(forKey key: String) -> Date? {
        if case let .date(value) = value(forKey: key) { value } else { nil }
    }

    /// A `[String: String]` dictionary, kept as its JSON text; empty when unset.
    func stringMap(forKey key: String) -> [String: String] {
        guard let text = string(forKey: key),
              let map = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return [:] }
        return map
    }

    // MARK: - Writing

    func set(_ value: Bool, forKey key: String) {
        moveInIfPending()
        update { $0[key] = .bool(value) }
    }

    func set(_ value: Int, forKey key: String) {
        moveInIfPending()
        update { $0[key] = .integer(value) }
    }

    func set(_ value: Double, forKey key: String) {
        moveInIfPending()
        update { $0[key] = .double(value) }
    }

    func set(_ value: String, forKey key: String) {
        moveInIfPending()
        update { $0[key] = .string(value) }
    }

    func set(_ value: Date, forKey key: String) {
        moveInIfPending()
        update { $0[key] = .date(value) }
    }

    func set(_ map: [String: String], forKey key: String) {
        guard let text = Self.encodedMap(map) else { return }
        set(text, forKey: key)
    }

    /// Remove the choice here and from where it was kept before it moved, in
    /// one step, so the old value never comes back.
    func removeObject(forKey key: String) {
        moveInIfPending()
        if stored(forKey: key) != nil {
            guard update({ $0[key] = nil }) else { return }
        }
        guard let moved = Self.movedKeys.first(where: { $0.key == key }) else { return }
        legacyDefaults(for: moved)?.removeObject(forKey: moved.old)
    }

    /// Remove every value whose key ends in `suffix`, as a profile's keys do once it is
    /// deleted (``ProfileScope/removeKeys(for:from:)``). Writes nothing when none does.
    func removeObjects(forKeysWithSuffix suffix: String) {
        let present = state.withLock { state in
            refresh(&state)
            return state.values.keys.contains { $0.hasSuffix(suffix) }
        }
        guard present else { return }
        update { values in values = values.filter { !$0.key.hasSuffix(suffix) } }
    }
}

nonisolated extension DeviceOnlyDefaults: DefaultsObjectStore {
    /// Keep a property list, or remove the value for `nil`. `false` when the value is not a
    /// property list, is data, an array or a dictionary and this is not
    /// ``profileValues(in:)``'s store (see ``Value``), or the file can't be read or written yet.
    @discardableResult
    func setPropertyList(_ value: Any?, forKey key: String) -> Bool {
        guard let value else {
            removeObject(forKey: key)
            return stored(forKey: key) == nil
        }
        guard let entry = Value(propertyList: value), holdsCollections || !entry.isCollection else {
            Logger.privacy.error("A device-only value this file can't hold was not saved")
            return false
        }
        moveInIfPending()
        return update { $0[key] = entry }
    }
}
