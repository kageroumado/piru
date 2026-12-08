// UserDefaults values Skip's SharedPreferences-backed defaults cannot hold: it silently drops an
// array or a dictionary, so each is stored as its JSON text, and read back by the `android…`
// readers that substitutions.txt sends `stringArray(forKey:)` and `dictionary(forKey:)` to.

import Foundation

extension UserDefaults {
    /// AndroidUserDefaults marks `stringArray(forKey:)` unavailable; the array is stored as JSON
    /// by ``set(_:forKey:)-([String])``.
    nonisolated func androidStringArray(forKey key: String) -> [String]? {
        guard let json = object(forKey: key) as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String].self, from: data)
    }

    /// Stores a string array as its JSON text. More specific than `set(_: Any?, forKey:)`, so
    /// every call site passing a `[String]` lands here.
    nonisolated func set(_ value: [String], forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        set(String(decoding: data, as: UTF8.self) as Any?, forKey: key)
    }

    /// Stores a dictionary of strings or numbers as its JSON text, which
    /// ``androidDictionary(forKey:)`` reads back. More specific than `set(_: Any?, forKey:)`, so
    /// every call site passing such a dictionary lands here.
    nonisolated func set<Value: Encodable>(_ value: [String: Value], forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        set(String(decoding: data, as: UTF8.self) as Any?, forKey: key)
    }

    /// AndroidUserDefaults marks `dictionary(forKey:)` unavailable. A dictionary stored by
    /// ``set(_:forKey:)-([String:Value])`` comes back with string or `Double` values (a whole
    /// number is a `Double`, so a cast to `[String: Double]` holds); a stored dictionary of any
    /// other kind comes back as the preferences hold it.
    nonisolated func androidDictionary(forKey key: String) -> [String: Any]? {
        if let json = object(forKey: key) as? String, let data = json.data(using: .utf8) {
            if let strings = try? JSONDecoder().decode([String: String].self, from: data) { return strings }
            if let numbers = try? JSONDecoder().decode([String: Double].self, from: data) { return numbers }
            return nil
        }
        return object(forKey: key) as? [String: Any]
    }

    /// The app-group suite on Android: the standard store, where the Settings UI writes
    /// (substitutions.txt, the `UserDefaults(suiteName:)` rule). Optional, as the suite
    /// initializer it replaces is.
    nonisolated static var androidAppGroup: UserDefaults? {
        .standard
    }
}
