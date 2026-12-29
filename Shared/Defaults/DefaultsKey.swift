import Foundation
import SwiftUI

/// A `UserDefaults` entry: its name, the type stored under it, the value read when nothing
/// is stored, and the suite it lives in. Every key the app reads is declared once, as a
/// static member with a line on what it holds: in `Shared/Defaults/WatchDefaults.swift`
/// when the watch reads it, `Shared/Defaults/SharedDefaults.swift` when an extension does,
/// and `Piru/Defaults/AppDefaults.swift` when only the app does.
///
/// ```swift
/// Defaults[.appLaunchCount] += 1               // the key's own suite
/// defaults[.timelineZoom]                       // a store the caller was handed
/// defaults[.searchHistory.perProfile]           // the open profile's copy
/// @AppStorage(.timelineZoom) private var zoom
/// ```
nonisolated struct DefaultsKey<Value: DefaultsValue>: Sendable {
    /// The string `UserDefaults` stores it under. Never rename a shipped key: what was
    /// stored under the old name is lost.
    let name: String
    let defaultValue: Value
    let suite: DefaultsSuite

    init(_ name: String, default defaultValue: Value, in suite: DefaultsSuite = .standard) {
        self.name = name
        self.defaultValue = defaultValue
        self.suite = suite
    }

    /// The suite's shared store, for a caller that has no store of its own to pass.
    var store: UserDefaults {
        suite.store
    }

    /// The value in the key's own suite.
    var value: Value {
        get { store[self] }
        nonmutating set { store[self] = newValue }
    }
}

/// The `UserDefaults` suite a key lives in.
nonisolated enum DefaultsSuite: Sendable {
    /// The app's own defaults.
    case standard
    /// The App Group's, which the widgets, the Live Activity and the share and intent
    /// extensions read too.
    case appGroup

    var store: UserDefaults {
        switch self {
        case .standard: .standard
        case .appGroup:
            #if os(watchOS)
                preconditionFailure("The watch app has no App Group")
            #else
                Self.appGroupStore
            #endif
        }
    }
}

nonisolated extension UserDefaults {
    /// The stored value, or the key's default when none is stored or it has another type.
    /// Setting `nil` on an optional key removes it.
    subscript<Value>(key: DefaultsKey<Value>) -> Value {
        get { Value.read(from: self, name: key.name) ?? key.defaultValue }
        set { newValue.write(to: self, name: key.name) }
    }

    /// Whether anything is stored under the key, so a stored default reads as set.
    func contains(_ key: DefaultsKey<some DefaultsValue>) -> Bool {
        object(forKey: key.name) != nil
    }

    /// Removes the stored value, so the key reads its default again.
    func remove(_ key: DefaultsKey<some DefaultsValue>) {
        removeObject(forKey: key.name)
    }
}

/// Reads and writes a key in its own suite, for a caller with no store of its own to pass:
/// `Defaults[.appLaunchCount] += 1`. A caller handed a store (a test's, an injected one)
/// uses `store[.key]`.
nonisolated enum Defaults {
    static subscript<Value>(key: DefaultsKey<Value>) -> Value {
        get { key.store[key] }
        set { key.store[key] = newValue }
    }

    static func contains(_ key: DefaultsKey<some DefaultsValue>) -> Bool {
        key.store.contains(key)
    }

    static func remove(_ key: DefaultsKey<some DefaultsValue>) {
        key.store.remove(key)
    }
}

// MARK: - Stored types

/// A type `UserDefaults` can hold. Each reads through the getter of its own type, so a
/// value reads exactly as `bool(forKey:)`, `integer(forKey:)` and the rest read it.
nonisolated protocol DefaultsValue: Sendable {
    /// The stored value, or `nil` when nothing of this type is stored.
    static func read(from defaults: UserDefaults, name: String) -> Self?
    func write(to defaults: UserDefaults, name: String)
}

nonisolated extension Bool: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Bool? {
        defaults.object(forKey: name) == nil ? nil : defaults.bool(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension Int: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Int? {
        defaults.object(forKey: name) == nil ? nil : defaults.integer(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension Double: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Double? {
        defaults.object(forKey: name) == nil ? nil : defaults.double(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension String: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> String? {
        defaults.string(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension Data: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Data? {
        defaults.data(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension Date: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Date? {
        defaults.object(forKey: name) as? Date
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension [String]: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> [String]? {
        defaults.stringArray(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

/// A property-list scalar that can be a dictionary's value.
nonisolated protocol DefaultsDictionaryValue: Sendable {}
extension String: DefaultsDictionaryValue {}
extension Double: DefaultsDictionaryValue {}
extension Int: DefaultsDictionaryValue {}
extension Bool: DefaultsDictionaryValue {}

nonisolated extension Dictionary: DefaultsValue where Key == String, Value: DefaultsDictionaryValue {
    static func read(from defaults: UserDefaults, name: String) -> Self? {
        defaults.dictionary(forKey: name) as? Self
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }
}

nonisolated extension Optional: DefaultsValue where Wrapped: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Wrapped?? {
        .some(Wrapped.read(from: defaults, name: name))
    }

    func write(to defaults: UserDefaults, name: String) {
        if let self {
            self.write(to: defaults, name: name)
        } else {
            defaults.removeObject(forKey: name)
        }
    }
}

/// An enum stored as its raw value: declare the conformance (`extension Sound: DefaultsValue {}`)
/// and these supply both requirements. A raw value no case matches reads as the default.
nonisolated extension DefaultsValue where Self: RawRepresentable, RawValue: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Self? {
        RawValue.read(from: defaults, name: name).flatMap(Self.init(rawValue:))
    }

    func write(to defaults: UserDefaults, name: String) {
        rawValue.write(to: defaults, name: name)
    }
}

// MARK: - AppStorage

/// `@AppStorage(.key)` reads the key's own suite and default. Pass `store:` only to read
/// another store (a test's, or one injected for a profile).
extension AppStorage {
    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == Bool {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == Int {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == Double {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == String {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == Data {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == String {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == Int {
        self.init(wrappedValue: key.defaultValue, key.name, store: store ?? key.appStorageStore)
    }

    #if os(Android)
        // SkipFuseUI's AppStorage holds no optionals: substitutions.txt stores an optional string
        // under `AndroidAppStorage.absent` and reads that back as nil.
        init(wrappedValue: Value, _ key: DefaultsKey<String?>, store: UserDefaults? = nil) where Value == String {
            self.init(wrappedValue: wrappedValue, key.name, store: store ?? key.appStorageStore)
        }
    #else
        init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == String? {
            self.init(key.name, store: store ?? key.appStorageStore)
        }

        init(_ key: DefaultsKey<Value>, store: UserDefaults? = nil) where Value == Data? {
            self.init(key.name, store: store ?? key.appStorageStore)
        }
    #endif
}

private nonisolated extension DefaultsKey {
    /// `nil` for the standard suite, so `@AppStorage` keeps reading the environment's
    /// `defaultAppStorage`, as a plain `@AppStorage("name")` does.
    var appStorageStore: UserDefaults? {
        suite == .standard ? nil : suite.store
    }
}
