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
    /// The store that keeps the value in place of the defaults it is read and written
    /// through, and the name it is kept under there, or `nil` to keep it in them. A key kept
    /// per profile answers a device-only file for any profile the user's own journal does not
    /// list (`perProfile`), so no key named for a decoy reaches a suite device backups carry.
    let relocation: Relocation?

    typealias Relocation = @Sendable (UserDefaults) -> (store: any DefaultsObjectStore, name: String)?

    init(
        _ name: String, default defaultValue: Value, in suite: DefaultsSuite = .standard,
        relocation: Relocation? = nil,
    ) {
        self.name = name
        self.defaultValue = defaultValue
        self.suite = suite
        self.relocation = relocation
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
    /// Setting `nil` on an optional key removes it. A relocated key reads and writes the
    /// store it names instead.
    subscript<Value>(key: DefaultsKey<Value>) -> Value {
        get {
            if let place = key.relocation?(self) {
                return Value(propertyList: place.store.object(forKey: place.name)) ?? key.defaultValue
            }
            return Value.read(from: self, name: key.name) ?? key.defaultValue
        }
        set {
            if let place = key.relocation?(self) {
                place.store.setPropertyList(newValue.propertyList, forKey: place.name)
            } else {
                newValue.write(to: self, name: key.name)
            }
        }
    }

    /// Whether anything is stored under the key, so a stored default reads as set.
    func contains(_ key: DefaultsKey<some DefaultsValue>) -> Bool {
        if let place = key.relocation?(self) { return place.store.object(forKey: place.name) != nil }
        return object(forKey: key.name) != nil
    }

    /// Removes the stored value, so the key reads its default again.
    func remove(_ key: DefaultsKey<some DefaultsValue>) {
        if let place = key.relocation?(self) {
            place.store.setPropertyList(nil, forKey: place.name)
        } else {
            removeObject(forKey: key.name)
        }
    }
}

/// A store outside `UserDefaults` that a key can be relocated to (``DefaultsKey/relocation``):
/// it keeps property-list values (`Bool`, `Int`, `Double`, `String`, `Data`, `Date`, and arrays
/// and string-keyed dictionaries of them) under names.
nonisolated protocol DefaultsObjectStore {
    func object(forKey key: String) -> Any?
    /// Store `value`, or remove what is stored for `nil`. `false`, changing nothing, when the
    /// value could not be kept.
    @discardableResult
    func setPropertyList(_ value: Any?, forKey key: String) -> Bool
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
///
/// A relocated key (``DefaultsKey/relocation``) keeps the value as a property list instead,
/// through ``propertyList`` and ``init(propertyList:)``; those coerce numbers as the
/// `UserDefaults` getters do.
nonisolated protocol DefaultsValue: Sendable {
    /// The stored value, or `nil` when nothing of this type is stored.
    static func read(from defaults: UserDefaults, name: String) -> Self?
    func write(to defaults: UserDefaults, name: String)
    /// The value a stored property list holds, or `nil` when it holds none of this type;
    /// `propertyList` is `nil` when nothing is stored.
    init?(propertyList: Any?)
    /// The property list the value is kept as; `nil` removes the key.
    var propertyList: Any? { get }
}

nonisolated extension Bool: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Bool? {
        defaults.object(forKey: name) == nil ? nil : defaults.bool(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        if let value = propertyList as? Bool {
            self = value
        } else if let value = Int(propertyList: propertyList) {
            self = value != 0
        } else {
            return nil
        }
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension Int: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Int? {
        defaults.object(forKey: name) == nil ? nil : defaults.integer(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        switch propertyList {
        case let value as Int: self = value
        case let value as Double:
            guard let whole = Int(exactly: value.rounded(.towardZero)) else { return nil }
            self = whole
        case let value as Bool: self = value ? 1 : 0
        default: return nil
        }
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension Double: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Double? {
        defaults.object(forKey: name) == nil ? nil : defaults.double(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        switch propertyList {
        case let value as Double: self = value
        case let value as Int: self = Double(value)
        case let value as Bool: self = value ? 1 : 0
        default: return nil
        }
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension String: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> String? {
        defaults.string(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        guard let value = propertyList as? String else { return nil }
        self = value
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension Data: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Data? {
        defaults.data(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        guard let value = propertyList as? Data else { return nil }
        self = value
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension Date: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> Date? {
        defaults.object(forKey: name) as? Date
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        guard let value = propertyList as? Date else { return nil }
        self = value
    }

    var propertyList: Any? {
        self
    }
}

nonisolated extension [String]: DefaultsValue {
    static func read(from defaults: UserDefaults, name: String) -> [String]? {
        defaults.stringArray(forKey: name)
    }

    func write(to defaults: UserDefaults, name: String) {
        defaults.set(self, forKey: name)
    }

    init?(propertyList: Any?) {
        guard let value = propertyList as? [String] else { return nil }
        self = value
    }

    var propertyList: Any? {
        self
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

    init?(propertyList: Any?) {
        guard let value = propertyList as? Self else { return nil }
        self = value
    }

    var propertyList: Any? {
        self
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

    /// Never fails: a value of another type reads as `nil`, as ``read(from:name:)`` does.
    init?(propertyList: Any?) {
        self = Wrapped(propertyList: propertyList)
    }

    var propertyList: Any? {
        self?.propertyList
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

    init?(propertyList: Any?) {
        guard let raw = RawValue(propertyList: propertyList), let value = Self(rawValue: raw) else { return nil }
        self = value
    }

    var propertyList: Any? {
        rawValue.propertyList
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
        assert(relocation == nil, "@AppStorage reads only UserDefaults: read a per-profile key through UserDefaults[key]")
        return suite == .standard ? nil : suite.store
    }
}
