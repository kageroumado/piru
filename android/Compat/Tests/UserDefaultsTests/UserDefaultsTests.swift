import Foundation
import Testing

/// Arrays and dictionaries kept as JSON text, because Android's defaults drop them
/// (substitutions.txt sends `stringArray(forKey:)` and `dictionary(forKey:)` to the readers).
@Suite("Android defaults collections")
struct UserDefaultsTests {
    private func defaults(_ name: String = #function) -> UserDefaults {
        let suite = "piru.tests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test
    func `A string array round-trips`() {
        let defaults = defaults()
        defaults.set(["a", "b", ""], forKey: "list")
        #expect(defaults.androidStringArray(forKey: "list") == ["a", "b", ""])
    }

    @Test
    func `A string dictionary round-trips as strings`() {
        let defaults = defaults()
        defaults.set(["sharer": "owner", "other": "me"], forKey: "map")
        #expect(defaults.androidDictionary(forKey: "map") as? [String: String] == ["sharer": "owner", "other": "me"])
    }

    @Test
    func `A number dictionary round-trips as doubles, whole numbers included`() {
        let defaults = defaults()
        let saved: [String: Double] = ["whole": 1_700_000_000_000, "fraction": 0.5]
        defaults.set(saved, forKey: "map")
        #expect(defaults.androidDictionary(forKey: "map") as? [String: Double] == saved)
    }

    @Test
    func `An empty dictionary reads back empty`() {
        let defaults = defaults()
        defaults.set([String: Double](), forKey: "map")
        #expect((defaults.androidDictionary(forKey: "map") as? [String: Double]) == [:])
        #expect((defaults.androidDictionary(forKey: "map") as? [String: String]) == [:])
    }

    @Test
    func `A later write replaces the dictionary`() {
        let defaults = defaults()
        defaults.set(["a": 1.0, "b": 2.0], forKey: "map")
        defaults.set(["c": 3.0], forKey: "map")
        #expect(defaults.androidDictionary(forKey: "map") as? [String: Double] == ["c": 3.0])
    }

    @Test
    func `Nothing stored reads as nil`() {
        let defaults = defaults()
        #expect(defaults.androidDictionary(forKey: "missing") == nil)
        #expect(defaults.androidStringArray(forKey: "missing") == nil)
    }

    @Test
    func `Removing the key clears the dictionary`() {
        let defaults = defaults()
        defaults.set(["a": "b"], forKey: "map")
        defaults.removeObject(forKey: "map")
        #expect(defaults.androidDictionary(forKey: "map") == nil)
    }
}
