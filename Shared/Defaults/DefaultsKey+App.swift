import Foundation

// The parts of `DefaultsKey` that need the app's identity and profiles. The watch app
// compiles `DefaultsKey.swift` without this file: it has no App Group and one journal.

nonisolated extension DefaultsSuite {
    /// The App Group's defaults, the one instance the app and its extensions share.
    static var appGroupStore: UserDefaults {
        ProfileRegistry.groupDefaults
    }
}

nonisolated extension DefaultsKey {
    /// The same key kept once per profile: the open journal's copy
    /// (``ProfileScope/key(_:)``).
    var perProfile: Self {
        forProfile(ProfileScope.currentID)
    }

    /// The same key kept for the profile `id`. Any profile but one the user's own journal
    /// lists keeps it in the device-only file beside the defaults it is read through
    /// (``ProfileScope/deviceOnlyStore(for:beside:)``). `@AppStorage` reads only defaults, so
    /// it never takes a per-profile key.
    func forProfile(_ id: UUID) -> Self {
        let isOwner = ProfileRegistry.isOwner(id)
        let scoped = ProfileScope.key(name, for: id, isOwner: isOwner)
        guard !isOwner else { return Self(scoped, default: defaultValue, in: suite) }
        let stored = ProfileScope.deviceOnlyName(scoped, in: suite)
        return Self(scoped, default: defaultValue, in: suite) { defaults in
            guard let store = ProfileScope.deviceOnlyStore(for: id, beside: defaults) else { return nil }
            return (store: store, name: stored)
        }
    }
}

// MARK: - Journal choices

/// A choice kept through a ``ChoiceStore``: the App Group's defaults while the user's own
/// journal shows and the device-only file while the decoy does, or the device-only file
/// alone. Declared beside the `DefaultsKey`s so every stored name is in one place.
nonisolated struct ChoiceKey<Value: ChoiceValue>: Sendable {
    let name: String
    let defaultValue: Value

    init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

nonisolated extension ChoiceStore {
    /// The stored value, or the key's default when none is stored or it has another type.
    /// Setting `nil` on an optional key removes it.
    subscript<Value>(key: ChoiceKey<Value>) -> Value {
        get { Value.read(from: self, name: key.name) ?? key.defaultValue }
        nonmutating set { newValue.write(to: self, name: key.name) }
    }

    func contains(_ key: ChoiceKey<some ChoiceValue>) -> Bool {
        object(forKey: key.name) != nil
    }

    func remove(_ key: ChoiceKey<some ChoiceValue>) {
        removeObject(forKey: key.name)
    }
}

/// A type a ``ChoiceStore`` can hold, read through the getter of its own type.
nonisolated protocol ChoiceValue: Sendable {
    static func read(from store: some ChoiceStore, name: String) -> Self?
    func write(to store: some ChoiceStore, name: String)
}

nonisolated extension Bool: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Bool? {
        store.object(forKey: name) == nil ? nil : store.bool(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension Int: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Int? {
        store.object(forKey: name) == nil ? nil : store.integer(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension Double: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Double? {
        store.object(forKey: name) == nil ? nil : store.double(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension String: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> String? {
        store.string(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension Date: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Date? {
        store.date(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension [String: String]: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> [String: String]? {
        store.object(forKey: name) == nil ? nil : store.stringMap(forKey: name)
    }

    func write(to store: some ChoiceStore, name: String) {
        store.set(self, forKey: name)
    }
}

nonisolated extension Optional: ChoiceValue where Wrapped: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Wrapped?? {
        .some(Wrapped.read(from: store, name: name))
    }

    func write(to store: some ChoiceStore, name: String) {
        if let self {
            self.write(to: store, name: name)
        } else {
            store.removeObject(forKey: name)
        }
    }
}

/// An enum kept as its raw value; a raw value no case matches reads as the default.
nonisolated extension ChoiceValue where Self: RawRepresentable, RawValue: ChoiceValue {
    static func read(from store: some ChoiceStore, name: String) -> Self? {
        RawValue.read(from: store, name: name).flatMap(Self.init(rawValue:))
    }

    func write(to store: some ChoiceStore, name: String) {
        rawValue.write(to: store, name: name)
    }
}
